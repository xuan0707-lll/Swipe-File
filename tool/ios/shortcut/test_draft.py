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
        template = plistlib.loads((out / "灵感库.unsigned.shortcut").read_bytes())
        check(template["WFWorkflowIcon"]["WFWorkflowIconGlyphNumber"] == 59511, "控制中心使用魔法棒图标")
        first, last = template["WFWorkflowActions"]
        params = last["WFWorkflowActionParameters"]
        ref = params["text"]["Value"]["attachmentsByRange"]["{0, 1}"]
        check(first["WFWorkflowActionIdentifier"] == "is.workflow.actions.getclipboard"
              and last["WFWorkflowActionIdentifier"].endswith(".SaveAndSendInspirationIntent")
              and ref["OutputUUID"] == first["WFWorkflowActionParameters"]["UUID"],
              "两步：获取剪贴板 → 灵感库，且参数接上一步输出")
        check(params["AppIntentDescriptor"]["Name"] == "灵感库", "动作归属灵感库")
        again = run(app, out)
        check(again.returncode != 0 and "已存在" in again.stderr, "目标已存在时停止，不覆盖")
        if sign:
            signed = (out / "灵感库.shortcut").read_bytes()
            # Signed shortcuts are Apple Encrypted Archives.
            check(signed[:4] == b"AEA1", "已签名，可在 iPhone 一键导入")


if __name__ == "__main__":
    main()
