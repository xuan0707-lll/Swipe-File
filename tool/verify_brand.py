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
assert f"const _notesVersion = '{version}';" in read('app/lib/release_notes.dart'), '请为本次发布填写对应的首页更新说明'
assert f"const appVersion = '{version}';" in read('app/lib/updates.dart')
mac = info('tool/mac/Info.plist')
android = ET.parse(root / 'app/android/app/src/main/AndroidManifest.xml').find('application')
assert manifest['name'] == manifest['action']['default_title'] == name, 'extension name'
assert mac['CFBundleShortVersionString'] == version
# The extension ships on its own schedule. Check both the manifest and the
# public download name, rather than requiring a new browser release per app fix.
extension = manifest['version']
assert re.fullmatch(r'[0-9]+(?:[.][0-9]+){2,3}', extension)
assert all(str(int(x)) == x and int(x) <= 65535 for x in extension.split('.'))
assert f'SwipeFile-Browser-{extension}.zip' in read('browser/README.md')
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


def verify_phone(app, expected_os):
    # Verify the built payload too. A green source test alone cannot detect
    # a build that picked up an older copy of the Flutter app.
    from zipfile import ZipFile
    if expected_os == 'ios' and app.is_dir():
        binary = (app / 'Frameworks/App.framework/App').read_bytes()
    else:
        with ZipFile(app) as archive:
            if expected_os == 'android':
                member = next((n for n in archive.namelist() if n.endswith('/libapp.so')),
                              'assets/flutter_assets/kernel_blob.bin')
            else:
                member = next(n for n in archive.namelist() if n.endswith('.app/Frameworks/App.framework/App'))
            binary = archive.read(member)
    def contains(text):
        return any(text.encode(enc) in binary for enc in ('utf-8', 'utf-16le'))
    for target in (version, 'https://github.com/xuan0707-lll?tab=repositories', '全部仓库', '本次更新'):
        if not contains(target):
            raise ValueError(f'{expected_os} 缺少当前版本标识或手机入口 {target}')
    if contains('开源协议'):
        raise ValueError(f'{expected_os} 仍包含旧版协议入口')
    print(f'PASS {expected_os} {version} 产物内包含全部仓库网址和本次更新，未发现旧协议入口')


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser()
    parser.add_argument('--android', type=Path, help='Final APK')
    parser.add_argument('--ios', type=Path, help='Final IPA or Runner.app')
    args = parser.parse_args()
    if args.android:
        verify_phone(args.android, 'android')
    if args.ios:
        verify_phone(args.ios, 'ios')
