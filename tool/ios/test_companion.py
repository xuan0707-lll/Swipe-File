"""Never publish a builder's paths or personal profiles in desktop companions."""
import plistlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

from companion import BUNDLE_ID, companion


class CompanionTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.bundle = self.root / 'Runner.app'
        self.output = self.root / 'device.ipa'
        self.control = self.bundle / 'PlugIns/InspirationControl.appex'
        self.control.mkdir(parents=True)
        for part, suffix in ((self.bundle, ''), (self.control, '.Control')):
            meta = dict(CFBundleIdentifier=BUNDLE_ID + suffix,
                        CFBundleSupportedPlatforms=['iPhoneOS'], CFBundleExecutable=part.stem)
            (part / 'Info.plist').write_bytes(plistlib.dumps(meta))
            (part / part.stem).write_bytes(b'binary-debug')

    def test_strip_both_executables_without_changing_inputs(self):
        def strip(command, **kwargs):
            self.assertIn('-S', command)
            Path(command[-1]).write_bytes(b'binary')
        with patch('subprocess.run', side_effect=strip):
            companion(self.bundle, self.output)
        with ZipFile(self.output) as archive:
            for part in (self.control, self.bundle):
                original = part / part.stem
                self.assertEqual(original.read_bytes(), b'binary-debug')
                self.assertEqual(archive.read('Payload/' + original.relative_to(self.root).as_posix()), b'binary')

    def test_residual_home_path_rejected_without_partial_output(self):
        (self.bundle / 'debug.txt').write_bytes(str(Path.home()).encode() + b'/Library/Build')
        with patch('subprocess.run'), self.assertRaises(ValueError):
            companion(self.bundle, self.output)
        self.assertFalse(self.output.exists())

    def test_signed_extension_rejected(self):
        (self.control / '_CodeSignature').mkdir()
        with self.assertRaises(ValueError):
            companion(self.bundle, self.output)
        self.assertFalse(self.output.exists())
