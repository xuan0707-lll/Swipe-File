#!/usr/bin/env python3
"""Package only the unsigned device build. Never ingest someone's personal signing data."""
import argparse
import hashlib
import plistlib
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

BUNDLE_ID = 'com.inspirationinbox.inspirationNext'


def companion(bundle: Path, output: Path):
    if bundle.name != 'Runner.app' or bundle.is_symlink():
        raise ValueError('请选择无签名的 Runner.app')
    for part, suffix in ((bundle, ''), (bundle / 'PlugIns/InspirationControl.appex', '.Control')):
        info = plistlib.loads((part / 'Info.plist').read_bytes())
        if (info['CFBundleIdentifier'] != BUNDLE_ID + suffix
                or 'iPhoneOS' not in info['CFBundleSupportedPlatforms']
                or not (part / info['CFBundleExecutable']).is_file()):
            raise ValueError('请使用灵感库 iPhone 真机包和对应的控制中心扩展。')
    files = sorted(bundle.rglob('*'))
    if any(path.is_symlink() or path.suffix.lower() in
           {'.mobileprovision', '.p12', '.pem', '.key', '.p8'} for path in files):
        raise ValueError('拒绝打包带有个人描述文件、密钥或符号链接的目录。')
    if (bundle / '_CodeSignature').exists():
        raise ValueError('请使用 build.py 生成的无签名包。')
    output.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(output, 'x', ZIP_DEFLATED) as archive:
        for path in files:
            if path.is_file():
                archive.write(path, 'Payload/Runner.app/' + path.relative_to(bundle).as_posix())
    return hashlib.sha256(output.read_bytes()).hexdigest()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    print(companion(args.bundle, args.output))
