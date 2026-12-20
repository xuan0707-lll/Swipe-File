"""Cross-check display names without changing upgrade identities."""
import json
from pathlib import Path
import plistlib
import re
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
def read(path):
    return (root / path).read_text(encoding='utf-8')

def info(path):
    return plistlib.loads((root / path).read_bytes())

name = '灵感库'
version, build = re.search(r'^version: ([\d.]+)\+(\d+)', read('app/pubspec.yaml'), re.M).groups()
manifest = json.loads(read('browser/manifest.json'))
mac = info('tool/mac/Info.plist')
android = ET.parse(root / 'app/android/app/src/main/AndroidManifest.xml').find('application')
assert manifest['name'] == manifest['action']['default_title'] == name, 'extension name'
assert mac['CFBundleShortVersionString'] == version
# A standalone extension fix can add a fourth component to the desktop version.
assert re.fullmatch(re.escape(version) + r'(?:\.[1-9][0-9]{0,4})?', manifest['version'])
assert int(manifest['version'].split('.')[-1]) <= 65535
assert mac['CFBundleVersion'] == build
assert mac['CFBundleIdentifier'] == 'com.inspirationinbox.next.dev'
assert mac['CFBundleDisplayName'] == name + '·预览版'
assert android.get('{http://schemas.android.com/apk/res/android}label') == name
assert 'applicationId = "com.inspirationinbox.inspiration_next"' in read('app/android/app/build.gradle.kts')
for target in ('Runner', 'InspirationControl'):
    assert info(f'app/ios/{target}/Info.plist')['CFBundleDisplayName'] == name
for suffix in ('', '.Control'):
    assert f'PRODUCT_BUNDLE_IDENTIFIER = com.inspirationinbox.inspirationNext{suffix};' in read('app/ios/Runner.xcodeproj/project.pbxproj')
assets = root / 'app/ios/Runner/Assets.xcassets'
assert (assets / 'CaptureMark.imageset/CaptureMark.png').read_bytes() == (assets / 'AppIcon.appiconset/Icon-App-60x60@3x.png').read_bytes()
assert 'systemImage: "wand.and.stars"' in read('app/ios/InspirationControl/Control.swift')
assert 'ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;' in read('app/ios/Runner.xcodeproj/project.pbxproj')
assert f'L"{name}"' in read('app/windows/runner/main.cpp')
assert f'"ProductName", "{name}"' in read('app/windows/runner/Runner.rc')
assert 'Swipe File' in read('app/lib/about.dart') and '/user/self' not in read('app/lib/about.dart')
assert "updateRepository = 'xuan0707-lll/inspiration-next'" in read('lib/update.dart')
print(f'PASS {name} / Swipe File {version}+{build} names, version and platform IDs')
