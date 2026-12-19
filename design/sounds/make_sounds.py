"""Generate the candidate capture earcons (original, synthesized, no third-party samples).

Run: python3 design/sounds/make_sounds.py   (needs numpy)
Writes WAV + CAF files next to this script.
"""
import subprocess
import wave
from pathlib import Path

import numpy as np

SR = 44100
OUT = Path(__file__).parent


def note(freq, dur, kind="bell", vol=0.5):
    t = np.arange(int(SR * dur)) / SR
    if kind == "bell":
        w = (np.sin(2 * np.pi * freq * t)
             + 0.35 * np.sin(2 * np.pi * freq * 2.76 * t) * np.exp(-t * 30)
             + 0.15 * np.sin(2 * np.pi * freq * 5.4 * t) * np.exp(-t * 50))
        env = np.exp(-t * 9)
    elif kind == "marimba":
        w = np.sin(2 * np.pi * freq * t) + 0.25 * np.sin(2 * np.pi * freq * 4 * t) * np.exp(-t * 60)
        env = np.exp(-t * 18)
    elif kind == "glass":
        w = np.sin(2 * np.pi * freq * t) + 0.5 * np.sin(2 * np.pi * freq * 3.01 * t) * np.exp(-t * 20)
        env = np.exp(-t * 7)
    elif kind == "pop":
        f = freq * (1 + 1.2 * (1 - np.exp(-t * 40)))
        w = np.sin(2 * np.pi * np.cumsum(f) / SR)
        env = np.exp(-t * 35)
    else:
        w = np.sin(2 * np.pi * freq * t)
        env = np.exp(-t * 12)
    attack = np.minimum(1, t / 0.004)  # 4 ms attack avoids clicks
    return vol * w * env * attack


def mix(parts, total):
    buf = np.zeros(int(SR * total))
    for start, sig in parts:
        i = int(SR * start)
        n = min(len(sig), len(buf) - i)
        buf[i:i + n] += sig[:n]
    buf *= np.minimum(1, (len(buf) - np.arange(len(buf))) / (SR * 0.03))
    return buf / np.max(np.abs(buf)) * 0.8


C6, D6, E6, G6, A5, C7 = 1046.5, 1174.7, 1318.5, 1568.0, 880.0, 2093.0
SOUNDS = {
    "1-清脆双音": mix([(0, note(E6, .3)), (.08, note(G6, .32))], .4),
    "2-木琴上扬": mix([(0, note(C6, .2, "marimba")), (.07, note(G6, .25, "marimba"))], .32),
    "3-玻璃叮": mix([(0, note(A5, .25, "glass", .35)), (.06, note(E6, .4, "glass"))], .45),
    "4-气泡啵": mix([(0, note(700, .12, "pop")), (.07, note(C7, .2, "sine", .35))], .28),
    "5-单音轻叮": mix([(0, note(D6, .35))], .35),
}

if __name__ == "__main__":
    for name, buf in SOUNDS.items():
        path = OUT / f"{name}.wav"
        with wave.open(str(path), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(SR)
            w.writeframes((buf * 32767).astype(np.int16).tobytes())
        subprocess.run(["afconvert", "-f", "caff", "-d", "LEI16", str(path), str(path.with_suffix(".caf"))],
                       check=True)
        print(f"{name}  {len(buf) / SR:.2f}s")
