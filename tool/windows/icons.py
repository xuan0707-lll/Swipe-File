#!/usr/bin/env python3
"""Generate app/windows/runner/resources/app_icon.ico from app/assets/icon.png (needs Pillow).

    python3 tool/windows/icons.py
"""
from pathlib import Path

from PIL import Image

root = Path(__file__).resolve().parents[2]
art = Image.open(root / "app/assets/icon.png").convert("RGBA")
assert art.size == (1024, 1024)
sizes = [16, 24, 32, 48, 64, 128, 256]
out = root / "app/windows/runner/resources/app_icon.ico"
# Each frame is resized straight from the source so small sizes are not resampled twice.
frames = [art.resize((s, s), Image.LANCZOS) for s in sizes]
frames[-1].save(out, format="ICO", sizes=[(s, s) for s in sizes], append_images=frames[:-1])
print("icon written to", out)
