"""Offline checks for the App Store Connect export path."""
from datetime import datetime, timedelta
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import distribution as dist


TEAM = 'T123456789'


def profile(identifier=dist.APP_ID, **fields):
    return {
        'TeamIdentifier': [TEAM], 'ApplicationIdentifierPrefix': ['PREFIX1234'],
        'ExpirationDate': datetime.utcnow() + timedelta(days=1),
        'Entitlements': {'application-identifier': 'PREFIX1234.' + identifier,
                         'beta-reports-active': True, 'get-task-allow': False},
        **fields,
    }


class DistributionTests(unittest.TestCase):
    def test_store_profiles(self):
        for identifier in (dist.APP_ID, dist.APP_ID + '.Control'):
            dist.check_profile(profile(identifier), identifier, TEAM)

    def test_reject_profiles_not_for_external_testing(self):
        for fields in [{'LocalProvision': True}, {'ProvisionedDevices': ['device']},
                       {'ProvisionsAllDevices': True}, {'TeamIdentifier': ['OTHER']},
                       {'ExpirationDate': datetime.utcnow() - timedelta(days=1)}]:
            with self.subTest(fields=fields), self.assertRaises(ValueError):
                dist.check_profile(profile(**fields), dist.APP_ID, TEAM)
        for key, value in [('get-task-allow', True), ('beta-reports-active', False)]:
            item = profile()
            item['Entitlements'][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                dist.check_profile(item, dist.APP_ID, TEAM)

    def test_widget_must_have_its_own_profile(self):
        with self.assertRaises(ValueError):
            dist.check_profile(profile(), dist.APP_ID + '.Control', TEAM)

    def test_export_uses_external_testflight_without_upload(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'Info.plist').write_bytes(plistlib.dumps({
                'ApplicationProperties': {'Team': TEAM, 'CFBundleIdentifier': dist.APP_ID},
            }))

            def export(command, **kwargs):
                self.assertNotIn('-allowProvisioningUpdates', command)
                options = plistlib.loads(command[command.index('-exportOptionsPlist') + 1].read_bytes())
                self.assertEqual(options['destination'], 'export')
                self.assertEqual(options['method'], 'app-store-connect')
                self.assertFalse(options['testFlightInternalTestingOnly'])
                output = command[command.index('-exportPath') + 1]
                output.mkdir()
                (output / 'Runner.ipa').touch()

            with patch.object(dist, 'ROOT', root), patch.object(dist, 'verify_actions'), \
                    patch.object(dist, 'developer_dir', return_value='/tools'), \
                    patch.object(dist, 'profile_for') as lookup, \
                    patch.object(dist, 'check_ipa') as check, \
                    patch.object(dist.subprocess, 'run', side_effect=export) as run:
                lookup.side_effect = [profile(), profile(LocalProvision=True)]
                with self.assertRaises(ValueError):
                    dist.export_archive(root, TEAM)
                run.assert_not_called()
                lookup.side_effect = [profile(ProvisionedDevices=['device'])] * 2
                dist.export_archive(root, TEAM)
                check.assert_called_once()


if __name__ == '__main__':
    unittest.main()
