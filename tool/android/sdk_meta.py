"""Print '<url> <checksum>' for the newest pinned-able Android/JDK download.

python3 sdk_meta.py jdk        -> Temurin 21 aarch64 macOS tarball + SHA-256 (Adoptium API)
python3 sdk_meta.py cmdline    -> newest commandlinetools-mac zip + SHA-1 (Google repository XML)
"""
import json
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "inspiration-next-setup/1.0"})
    return urllib.request.urlopen(request, timeout=30)


def jdk():
    url = "https://api.adoptium.net/v3/assets/latest/21/hotspot?os=mac&architecture=aarch64&image_type=jdk&vendor=eclipse"
    pkg = json.load(fetch(url))[0]["binary"]["package"]
    return pkg["link"], pkg["checksum"]


def cmdline():
    xml = fetch("https://dl.google.com/android/repository/repository2-3.xml").read()
    best = None
    for archive in ET.fromstring(xml).iter():
        if not archive.tag.endswith("archive"):
            continue
        url = next((e.text for e in archive.iter() if e.tag.endswith("url")), "") or ""
        m = re.fullmatch(r"commandlinetools-mac-(\d+)_latest\.zip", url)
        if m:
            checksum = next(e.text for e in archive.iter() if e.tag.endswith("checksum"))
            if best is None or int(m[1]) > best[0]:
                best = (int(m[1]), url, checksum)
    return "https://dl.google.com/android/repository/" + best[1], best[2]


if __name__ == "__main__":
    print(*{"jdk": jdk, "cmdline": cmdline}[sys.argv[1]]())
