#!/usr/bin/env python3
"""Build a local unsigned action template. This never signs, imports or runs it."""
import argparse
import json
import plistlib
import re
import subprocess
import sys
import uuid
from pathlib import Path


ROOT = Path(__file__).resolve().parents[3]
INTENT = "SaveAndSendInspirationIntent"
CLIPBOARD = "is.workflow.actions.getclipboard"


def make_template(app):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    bundle = info["CFBundleIdentifier"]
    if bundle != "com.inspirationinbox.inspirationNext":
        raise ValueError("请选择新版灵感库的 iOS 真机包。")
    metadata = json.loads((app / "Metadata.appintents/extract.actionsdata").read_bytes())
    action = metadata["actions"][INTENT]
    if (action["identifier"] != INTENT or not action["isDiscoverable"]
            or action.get("openAppWhenRun", False)):
        raise ValueError("真机包未提供预期的后台收藏动作。")
    parameter, = action["parameters"]
    if (parameter["name"] != "text" or not parameter["isInput"]
            or parameter["valueType"]["primitive"]["wrapper"]["typeIdentifier"] != 0):
        raise ValueError("请先核对收藏动作的文本参数。")
    sig = subprocess.run(["/usr/bin/codesign", "-dv", str(app)],
                         capture_output=True, text=True)
    if sig.returncode:
        raise ValueError("此包没有可用的签名信息。请在已安装应用的 iPhone 上手动添加快捷指令。")
    team = re.search(r"(?m)^TeamIdentifier=([A-Z0-9]{10})$", sig.stderr)
    if not team:
        raise ValueError("请指定已经签名的真机包。")

    shortcut_info = Path("/System/Applications/Shortcuts.app/Contents/Info.plist")
    client_version = plistlib.loads(shortcut_info.read_bytes())["CFBundleVersion"]
    previous_id = str(uuid.uuid4()).upper()
    return {
        "WFWorkflowClientVersion": client_version,
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59511},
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
                        "TeamIdentifier": team.group(1),
                        "BundleIdentifier": bundle,
                        "Name": info["CFBundleDisplayName"],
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--out", type=Path, default=ROOT / "dist/ios/shortcut")
    parser.add_argument("--sign", action="store_true",
                        help="用 shortcuts sign --mode anyone 签名；苹果会收到一份副本用于验证")
    args = parser.parse_args()
    try:
        template = make_template(args.app)
    except ValueError as error:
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
    print("已签名，可在 iPhone 上打开导入。", signed.name)


if __name__ == "__main__":
    main()
