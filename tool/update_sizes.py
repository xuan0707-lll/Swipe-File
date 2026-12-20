"""Measure the final release files BEFORE hashing latest.json for SHA256SUMS.

Run python3 tool/update_sizes.py new/latest.json --previous old/latest.json
with each manifest beside its release packages. Add --check to validate.
"""
import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
from urllib.parse import unquote, urlsplit
from zipfile import ZipFile


def unpacked(archive):
    return sum(entry.file_size for entry in archive.infolist() if not entry.is_dir())


def measure(path, manifest):
    sizes = {}
    assets = manifest['assets']
    for platform in ('android', 'macos', 'windows'):
        asset = assets[platform]
        name = unquote(urlsplit(asset['url']).path.rsplit('/', 1)[-1])
        suffix = '.apk' if platform == 'android' else '.zip'
        if not name.endswith(suffix) or '/' in name or '\\' in name:
            raise ValueError(f'Invalid {platform} package name')
        package = path.parent / name
        digest = hashlib.sha256()
        with package.open('rb') as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b''):
                digest.update(block)
        if digest.hexdigest() != asset['sha256'].lower():
            raise ValueError(f'{name} does not match its SHA-256')
        with ZipFile(package) as archive:
            sizes[platform] = {'appBytes': unpacked(archive),
                               'downloadBytes': package.stat().st_size}
            for entry in archive.infolist():
                if entry.filename.split('/')[-1] != 'Inspiration-iPhone.ipa':
                    continue
                # The iPhone IPA is part of the computer download, never
                # a separate OTA installer. Don't quote a phone download size.
                with ZipFile(BytesIO(archive.read(entry))) as ipa:
                    ios = {'appBytes': unpacked(ipa)}
                if sizes.setdefault('ios', ios) != ios:
                    raise ValueError('Different iPhone payloads on Mac and Windows')
    return sizes


def add_sizes(path, previous=None):
    manifest = json.loads(path.read_text(encoding='utf-8'))
    sizes = measure(path, manifest)
    if previous:
        old = json.loads(previous.read_text(encoding='utf-8'))
        if manifest['version'] == old['version']:
            raise ValueError('Expected a previous release')
        old_sizes = measure(previous, old)
        for platform, values in sizes.items():
            if platform in old_sizes:
                values.update(previousVersion=old['version'],
                              previousBytes=old_sizes[platform]['appBytes'])
    manifest['sizes'] = sizes
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('--previous', type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--output', type=Path)
    mode.add_argument('--check', action='store_true')
    args = parser.parse_args()
    measured = add_sizes(args.manifest, args.previous)
    if args.check:
        if json.loads(args.manifest.read_text(encoding='utf-8')) != measured:
            parser.error('Recalculate release sizes before creating checksums')
    else:
        destination = args.output or args.manifest
        destination.write_text(json.dumps(measured, ensure_ascii=False, indent=2) + '\n',
                               encoding='utf-8')
    print(json.dumps(measured['sizes'], indent=2))


if __name__ == '__main__':
    main()
