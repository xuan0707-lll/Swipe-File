#!/usr/bin/env python3
"""Package only the unsigned device build. Never ingest someone's personal signing data."""
import argparse
import hashlib
import plistlib
import shutil
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

BUNDLE_ID = 'com.inspirationinbox.inspirationNext'


def companion(bundle: Path, output: Path):
    if bundle.name != 'Runner.app' or bundle.is_symlink():
        raise ValueError('请选择无签名的 Runner.app')
    executables = set()
    for part, suffix in ((bundle, ''), (bundle / 'PlugIns/InspirationControl.appex', '.Control')):
        info = plistlib.loads((part / 'Info.plist').read_bytes())
        if (info['CFBundleIdentifier'] != BUNDLE_ID + suffix
                or 'iPhoneOS' not in info['CFBundleSupportedPlatforms']
                or info['CFBundleExecutable'] != part.stem or not (part / part.stem).is_file()):
            raise ValueError('请使用灵感库 iPhone 真机包和对应的控制中心扩展。')
        executables.add(part / part.stem)
    files = sorted(bundle.rglob('*'))
    if any(path.is_symlink() or path.suffix.lower() in
           {'.mobileprovision', '.p12', '.pem', '.key', '.p8'} for path in files):
        raise ValueError('拒绝打包带有个人描述文件、密钥或符号链接的目录。')
    # Flutter embeds ad-hoc signed frameworks even in unsigned builds.
    if any((exe.parent / '_CodeSignature').exists() for exe in executables):
        raise ValueError('请使用 build.py 生成的无签名包。')
    output.parent.mkdir(parents=True, exist_ok=True)
    # An unsigned release build can retain N_OSO records pointing to the
    # developer's DerivedData. Strip only copies, keeping exports untouched.
    with tempfile.TemporaryDirectory() as temporary:
        staged = Path(temporary) / 'device.ipa'
        with ZipFile(staged, 'x', ZIP_DEFLATED) as archive:
            for path in files:
                if not path.is_file():
                    continue
                src = path
                if path in executables:
                    src = Path(temporary) / path.name
                    shutil.copyfile(path, src)
                    subprocess.run(['/usr/bin/xcrun', 'strip', '-S', str(src)], check=True)
                    shutil.copymode(path, src)
                data = src.read_bytes()
                if str(Path.home()).encode() + b'/' in data or b'/Library/Developer/Xcode/DerivedData/' in data:
                    raise ValueError('打包内容仍含有构建机路径，请清理后再打包。')
                archive.write(src, 'Payload/Runner.app/' + path.relative_to(bundle).as_posix())
        with staged.open('rb') as source, output.open('xb') as target:
            shutil.copyfileobj(source, target)
    return hashlib.sha256(output.read_bytes()).hexdigest()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    print(companion(args.bundle, args.output))
