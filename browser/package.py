"""Bundle the Chrome extension in a desktop build, or export a standalone ZIP."""
import argparse
import base64
import hashlib
import json
import shutil
import zipfile
from pathlib import Path


FILES = ('manifest.json', 'icon.png', 'page.js', 'bridge.js', 'background.js',
         'popup.css', 'popup.html', 'popup.js')


def build(bundle_in=None):
    source = Path(__file__).resolve().parent
    repo = source.parent
    for name in FILES:
        path = source / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f'浏览器扩展缺少有效的运行文件 {name}')
    manifest = json.loads((source / 'manifest.json').read_text('utf-8'))
    digest = hashlib.sha256(base64.b64decode(manifest['key'])).hexdigest()
    extension = digest[:32].translate(str.maketrans('0123456789abcdef', 'abcdefghijklmnop'))
    if f"extensionId: '{extension}'" not in (repo / 'app/lib/controller.dart').read_text('utf-8'):
        raise ValueError('浏览器扩展与电脑端的标识不一致')
    dest = bundle_in if bundle_in is not None else repo / 'dist' / manifest['version']
    folder = dest / '灵感库网页扩展'
    # Never merge a desktop build with a pre-existing extension directory.
    folder.mkdir(parents=True, exist_ok=bundle_in is None)
    for name in FILES:
        shutil.copyfile(source / name, folder / name)
    if bundle_in is not None:
        return
    archive = dest / f"灵感库网页扩展-{manifest['version']}.zip"
    with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED) as out:
        for name in FILES:
            out.write(folder / name, name)
    shutil.copyfile(source / 'README.md', dest / '网页扩展使用说明.md')
    print(archive)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bundle-in', type=Path, metavar='DIR',
                        help='Place only the unpacked extension inside this desktop staging directory.')
    build(parser.parse_args().bundle_in)
