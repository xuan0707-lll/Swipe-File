"""Use tiny release archives, never the user's downloads."""
import hashlib
from io import BytesIO
import json
from pathlib import Path
import sys
import tempfile
import unittest
from zipfile import ZIP_DEFLATED, ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tool'))
from update_sizes import add_sizes


def archive(name, payload):
    data = BytesIO()
    with ZipFile(data, 'w', compression=ZIP_DEFLATED) as package:
        package.writestr(name, payload)
    return data.getvalue()


def release(root, version, count):
    folder = root / version
    folder.mkdir()
    assets = {}
    for os in ('macos', 'windows', 'android'):
        if os == 'android':
            body = archive('classes.dex', bytes(count))
        else:
            body = archive('test/Inspiration-iPhone.ipa',
                           archive('Payload/Runner.app/Runner', bytes(count + 1)))
        name = os + ('.apk' if os == 'android' else '.zip')
        (folder / name).write_bytes(body)
        assets[os] = {'url': 'https://example.org/' + name,
                      'sha256': hashlib.sha256(body).hexdigest()}
    path = folder / 'latest.json'
    path.write_text(json.dumps({'version': version, 'assets': assets}), encoding='utf-8')
    return path


class ReleaseSizes(unittest.TestCase):
    def test_measure_release(self):
        with tempfile.TemporaryDirectory() as tmp:
            old = release(Path(tmp), '0.1.0', 5000)
            new = release(Path(tmp), '0.1.1', 6000)
            sizes = add_sizes(new, old)['sizes']
            self.assertEqual(sizes['android'], {
                'appBytes': 6000, 'previousBytes': 5000, 'previousVersion': '0.1.0',
                'downloadBytes': (new.parent / 'android.apk').stat().st_size})
            self.assertEqual(sizes['ios']['appBytes'], 6001)
            self.assertNotIn('downloadBytes', sizes['ios'])
            self.assertNotIn('previousBytes', add_sizes(new)['sizes']['windows'])
            (new.parent / 'android.apk').write_bytes(b'bad package')
            with self.assertRaisesRegex(ValueError, 'SHA-256'):
                add_sizes(new, old)


if __name__ == '__main__':
    unittest.main()
