import hashlib
from pathlib import Path
import plistlib
import tempfile
import unittest
from zipfile import ZipFile

from complete_preview import finish


class PortablePreview(unittest.TestCase):
    def test_win_and_posix_zip_names(self):
        with tempfile.TemporaryDirectory() as root:
            phone, stage, output = (Path(root) / n for n in ('app.ipa','win.zip','out.zip'))
            with ZipFile(phone, 'w') as app:
                for sub, suffix in [('', ''), ('PlugIns/InspirationControl.appex/', '.Control')]:
                    base = 'Payload/Runner.app/' + sub
                    app.writestr(base + 'Info.plist', plistlib.dumps(dict(
                        CFBundleIdentifier='com.inspirationinbox.inspirationNext' + suffix,
                        CFBundleSupportedPlatforms=['iPhoneOS'], CFBundleExecutable='exe')))
                    app.writestr(base + 'exe', b'fixture')
            helper = b'MZdummy'
            sha = hashlib.sha256(helper).hexdigest()
            entries = {'data/app.so': (sha + hashlib.sha256(phone.read_bytes()).hexdigest()).encode(),
                       'SwipeFileSigner.exe': helper, 'inspiration_next.exe': b'MZapp',
                       'Sidelight-LICENSE': b'license'}
            for separator in ('/', chr(92)):
                with ZipFile(stage, 'w') as win:
                    for name, data in entries.items():
                        win.writestr(('InspirationNext/' + name).replace('/', separator), data)
                finish(stage, phone, output, sha)
                with ZipFile(output) as result:
                    self.assertEqual(result.read('InspirationNext/data/app.so'), entries['data/app.so'])
                    self.assertEqual(result.read('InspirationNext/Inspiration-iPhone.ipa'), phone.read_bytes())
                    self.assertIsNone(result.testzip())
                output.unlink()
                with ZipFile(stage, 'a') as win:
                    win.writestr('InspirationNext/DATA/App.so', b'collision')
                with self.assertRaises(ValueError):
                    finish(stage, phone, output, sha)
                self.assertFalse(output.exists())
