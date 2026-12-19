#!/usr/bin/env python3
"""Generate app/macos/Runner/Assets.xcassets/AppIcon.appiconset from app/assets/icon.png (needs Pillow).

    python3 tool/mac/icons.py

tool/mac/build.sh packs AppIcon.icns from app/assets/icon.png directly; this
keeps the Flutter macOS asset catalog in step with it.
"""
import json
from pathlib import Path

from PIL import Image

root = Path(__file__).resolve().parents[2]
art = Image.open(root / "app/assets/icon.png").convert("RGBA")
assert art.size == (1024, 1024)
folder = root / "app/macos/Runner/Assets.xcassets/AppIcon.appiconset"
catalog = json.loads((folder / "Contents.json").read_text())
done = set()
for slot in catalog["images"]:
    name = slot["filename"]
    if name in done:
        continue
    assert name.startswith("app_icon_") and name.endswith(".png") and "/" not in name
    side = round(float(slot["size"].split("x")[0]) * float(slot["scale"].rstrip("x")))
    art.resize((side, side), Image.LANCZOS).save(folder / name, optimize=True)
    done.add(name)
print(f"Generated {len(done)} macOS icon files.")
