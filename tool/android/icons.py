#!/usr/bin/env python3
"""Generate Android launcher icons from app/assets/icon.png (needs Pillow).

    python3 tool/android/icons.py

Adaptive icon: background = the squircle colour (#FBFBFA), foreground = the
whole artwork scaled so the squircle spans the 66 dp safe zone of the 108 dp
canvas (the white card then stays clear of every launcher mask shape). Legacy ic_launcher.png files are the artwork itself.
"""
from pathlib import Path

from PIL import Image

root = Path(__file__).resolve().parents[2]
art = Image.open(root / "app/assets/icon.png").convert("RGBA")
assert art.size == (1024, 1024)
res = root / "app/android/app/src/main/res"
squircle = 864  # artwork squircle spans x/y 80..944
canvas = squircle * 108 // 66
foreground = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
foreground.paste(art, ((canvas - 1024) // 2, (canvas - 1024) // 2), art)

for name, scale in {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}.items():
    folder = res / f"mipmap-{name}"
    folder.mkdir(exist_ok=True)
    art.resize((round(48 * scale),) * 2, Image.LANCZOS).save(folder / "ic_launcher.png", optimize=True)
    foreground.resize((round(108 * scale),) * 2, Image.LANCZOS).save(
        folder / "ic_launcher_foreground.png", optimize=True)

(res / "values/ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    '    <color name="ic_launcher_background">#FBFBFA</color>\n</resources>\n')
(res / "mipmap-anydpi-v26").mkdir(exist_ok=True)
(res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background"/>\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
    '    <monochrome android:drawable="@drawable/ic_collect_monochrome"/>\n'
    '</adaptive-icon>\n')
print("icons written to", res)
