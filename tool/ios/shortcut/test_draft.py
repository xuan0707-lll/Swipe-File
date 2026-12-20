#!/usr/bin/env python3
"""Check the one-tap shortcut generator against a signed Runner.app.

    python3 -B tool/ios/shortcut/test_draft.py <signed Runner.app> [--sign]

Writes only into a new temporary directory. --sign also runs
`shortcuts sign --mode anyone`, which sends a copy to Apple for verification.
"""
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

DRAFT = Path(__file__).with_name("draft.py")


def run(app, out, *extra):
    return subprocess.run([sys.executable, "-B", str(DRAFT), str(app), "--out", str(out), *extra],
                          capture_output=True, text=True)


def check(ok, title):
    if not ok:
        raise SystemExit("FAIL " + title)
    print("PASS " + title)


def main():
    app = Path(sys.argv[1])
    sign = "--sign" in sys.argv[2:]
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "shortcut"
        result = run(app, out, *(["--sign"] if sign else []))
        check(result.returncode == 0, "生成快捷指令：" + result.stderr.strip())
        template = plistlib.loads((out / "存到灵感库.unsigned.shortcut").read_bytes())
        check(template["WFWorkflowIcon"]["WFWorkflowIconGlyphNumber"] == 61440, "后台收藏使用默认应用图标，魔法棒仅用于控制中心控件")
        first, last = template["WFWorkflowActions"]
        params = last["WFWorkflowActionParameters"]
        ref = params["text"]["Value"]["attachmentsByRange"]["{0, 1}"]
        bundle = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"]
        descriptor = params["AppIntentDescriptor"]
        check(first["WFWorkflowActionIdentifier"] == "is.workflow.actions.getclipboard"
              and last["WFWorkflowActionIdentifier"] == bundle + ".SaveAndSendInspirationIntent"
              and ref["OutputUUID"] == first["WFWorkflowActionParameters"]["UUID"],
              "两步：获取剪贴板 → 灵感库，且参数接上一步输出")
        check(descriptor["Name"] == "灵感库" and descriptor["BundleIdentifier"] == bundle,
              "动作绑定指定的灵感库应用")
        again = run(app, out)
        check(again.returncode != 0 and "已存在" in again.stderr, "目标已存在时停止，不覆盖")
        if sign:
            signed = (out / "存到灵感库.shortcut").read_bytes()
            # Signed shortcuts are Apple Encrypted Archives.
            check(signed[:4] == b"AEA1", "签名输出包含 AEA1 文件头，尚未验证真机导入")


if __name__ == "__main__":
    main()
