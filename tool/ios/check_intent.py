#!/usr/bin/env python3
"""Check the App Intents metadata Xcode wrote into a built Runner.app.

Reads only <Runner.app>/Metadata.appintents/extract.actionsdata. No device,
signing, clipboard or Shortcuts database access.
"""
import json
import sys
from pathlib import Path

INTENT = "SaveAndSendInspirationIntent"
NAME = "灵感库"


def key(value):
    return value.get("key") if isinstance(value, dict) else value


def problems(app):
    data = json.loads((Path(app) / "Metadata.appintents/extract.actionsdata").read_bytes())
    found = []
    action = data["actions"].get(INTENT)
    if action is None:
        return [f"缺少动作 {INTENT}"]
    if key(action.get("title")) != NAME:
        found.append(f"动作标题应为 {NAME}，实际为 {key(action.get('title'))}")
    description = key((action.get("descriptionMetadata") or {}).get("descriptionText")) or ""
    if not description or len(description) > 30 or "「" in description:
        found.append(f"动作描述应为一句短话：{description}")
    if action.get("openAppWhenRun", False):
        found.append("动作不能打开 App")
    if not action.get("isDiscoverable"):
        found.append("动作应能在快捷指令里找到")
    shortcuts = [s for s in data.get("autoShortcuts", []) if s.get("actionIdentifier") == INTENT]
    if len(shortcuts) != 1:
        found.append("AppShortcuts 应只提供一个灵感库快捷指令")
    else:
        shortcut = shortcuts[0]
        if key(shortcut.get("shortTitle")) != NAME:
            found.append(f"shortTitle 应为 {NAME}")
        phrases = [key(p) for p in shortcut.get("phraseTemplates", [])]
        if not phrases or not all("${applicationName}" in p for p in phrases):
            found.append(f"每条短语都要含应用名：{phrases}")
        if not any("收藏" in p for p in phrases):
            found.append(f"短语里应有“用灵感库收藏”之类：{phrases}")
        if not shortcut.get("systemImageName") and not shortcut.get("imageName"):
            found.append("快捷指令需要图标")
    return found


def main():
    found = problems(sys.argv[1])
    for item in found:
        print("FAIL", item)
    if found:
        sys.exit(1)
    print("PASS 构建产物含灵感库动作与 AppShortcuts")


if __name__ == "__main__":
    main()
