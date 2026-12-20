#!/usr/bin/env python3
"""生成「灵感库」后台收藏快捷指令。仅在指定 --sign 时调用 Mac 系统签名。"""
import argparse
import json
import plistlib
import re
import subprocess
import sys
import uuid
from pathlib import Path


ROOT = Path(__file__).resolve().parents[3]
BUNDLE = "com.inspirationinbox.inspirationNext"
INTENT = "SaveAndSendInspirationIntent"
CLIPBOARD = "is.workflow.actions.getclipboard"


def validate_identity(bundle, team):
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise ValueError("请输入由 10 位大写字母或数字组成的开发团队标识。")
    if bundle not in (BUNDLE, f"{BUNDLE}.{team}"):
        raise ValueError("请核对灵感库主应用的包标识。个人签名的包名后缀须与开发团队标识一致。")


def make_template(app):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    bundle = info["CFBundleIdentifier"]
    metadata = json.loads((app / "Metadata.appintents/extract.actionsdata").read_bytes())
    action = metadata["actions"][INTENT]
    if (action["identifier"] != INTENT or not action["isDiscoverable"]
            or action.get("openAppWhenRun", False)):
        raise ValueError("真机包未提供预期的后台收藏动作。")
    parameter, = action["parameters"]
    if (parameter["name"] != "text" or not parameter["isInput"] or not parameter["isOptional"]
            or parameter["valueType"]["primitive"]["wrapper"]["typeIdentifier"] != 0):
        raise ValueError("请先核对收藏动作的文本参数。")
    sig = subprocess.run(["/usr/bin/codesign", "-dv", str(app.resolve())],
                         capture_output=True, text=True)
    if sig.returncode:
        raise ValueError("请指定已完成签名的 iPhone 主应用包。")
    teams = re.findall(r"(?m)^TeamIdentifier=(.*)$", sig.stderr)
    if len(teams) != 1:
        raise ValueError("未能确定应用签名的开发团队标识。")
    return template_for_identity(bundle, teams[0], info["CFBundleDisplayName"])


def client_version():
    shortcut_info = Path("/System/Applications/Shortcuts.app/Contents/Info.plist")
    return plistlib.loads(shortcut_info.read_bytes())["CFBundleVersion"]


def template_for_identity(bundle, team, name="灵感库"):
    validate_identity(bundle, team)
    previous_id = str(uuid.uuid4()).upper()
    return {
        "WFWorkflowClientVersion": client_version(),
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        # Default glyph lets Shortcuts attribute the workflow to the single
        # app intent. A custom wand overrides the app icon during execution.
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 61440},
        "WFWorkflowTypes": [],
        "WFQuickActionSurfaces": [],
        "WFWorkflowInputContentItemClasses": [],
        "WFWorkflowOutputContentItemClasses": [],
        "WFWorkflowImportQuestions": [],
        "WFWorkflowHasShortcutInputVariables": False,
        "WFWorkflowHasOutputFallback": False,
        "WFWorkflowActions": [
            {
                "WFWorkflowActionIdentifier": CLIPBOARD,
                "WFWorkflowActionParameters": {"UUID": previous_id},
            },
            {
                "WFWorkflowActionIdentifier": bundle + "." + INTENT,
                "WFWorkflowActionParameters": {
                    "UUID": str(uuid.uuid4()).upper(),
                    "AppIntentDescriptor": {
                        "TeamIdentifier": team,
                        "BundleIdentifier": bundle,
                        "Name": name,
                        "AppIntentIdentifier": INTENT,
                    },
                    "text": {
                        "WFSerializationType": "WFTextTokenString",
                        "Value": {
                            "string": "\ufffc",
                            "attachmentsByRange": {
                                "{0, 1}": {
                                    "Type": "ActionOutput",
                                    "OutputUUID": previous_id,
                                    "OutputName": "剪贴板",
                                },
                            },
                        },
                    },
                },
            },
        ],
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("app", type=Path, nargs="?", help="已签名的 Runner.app 路径")
    parser.add_argument("--team", help="实际签名团队标识，须与 --bundle 同时使用")
    parser.add_argument("--bundle", help="已安装的灵感库主应用的完整包标识")
    parser.add_argument("--out", type=Path, default=ROOT / "dist/ios/shortcut")
    parser.add_argument("--sign", action="store_true",
                        help="使用 shortcuts sign --mode anyone 签名，苹果会收到一份副本用于验证")
    args = parser.parse_args(argv)
    if args.app is not None and (args.team is not None or args.bundle is not None):
        parser.error("应用包路径与 --team、--bundle 不能同时使用。")
    if args.app is None and (args.team is None or args.bundle is None):
        parser.error("请提供应用包路径，或同时指定 --team 和 --bundle。")
    try:
        template = (make_template(args.app) if args.app is not None
                    else template_for_identity(args.bundle, args.team))
    except (ValueError, OSError, KeyError, TypeError, plistlib.InvalidFileException) as error:
        parser.error(str(error))
    payload = plistlib.dumps(template, fmt=plistlib.FMT_BINARY)
    first, last = plistlib.loads(payload)["WFWorkflowActions"]
    ref = last["WFWorkflowActionParameters"]["text"]["Value"]["attachmentsByRange"]["{0, 1}"]
    if ref["OutputUUID"] != first["WFWorkflowActionParameters"]["UUID"]:
        raise ValueError("剪贴板变量与上一步输出不一致。")
    out = args.out / "灵感库.unsigned.shortcut"
    signed = args.out / "灵感库.shortcut"
    for target in (out, signed) if args.sign else (out,):
        if target.exists():
            sys.exit(f"{target.name} 已存在，未覆盖。")
    args.out.mkdir(parents=True, exist_ok=True, mode=0o700)
    with out.open("xb") as f:
        f.write(payload)
    if not args.sign:
        print("已生成未签名模板，未验证 iPhone 导入或执行。", out.name)
        return
    subprocess.run(["/usr/bin/shortcuts", "sign", "--mode", "anyone",
                    "--input", str(out), "--output", str(signed)], check=True)
    if not signed.is_file() or signed.read_bytes()[:4] != b"AEA1":
        sys.exit("签名输出异常，请检查「快捷指令」的签名结果。")
    print("已生成签名文件。请在目标 iPhone 上确认添加并检查收藏结果。", signed.name)


if __name__ == "__main__":
    main()
