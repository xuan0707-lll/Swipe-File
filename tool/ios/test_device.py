"""Offline checks for iPhone selection. Run with python3 -B tool/ios/test_device.py."""
import json
import unittest
from unittest.mock import patch

import device


def phone(identifier="target", **overrides):
    return {
        "platform": "com.apple.platform.iphoneos",
        "modelCode": "iPhone17,1",
        "identifier": identifier,
        "simulator": False,
        "available": True,
        "interface": "network",
        **overrides,
    }


class PhoneSelectionTests(unittest.TestCase):
    def setUp(self):
        process = patch.object(device.subprocess, "run")
        self.run = process.start()
        self.addCleanup(process.stop)

    def devices(self, *items):
        self.run.return_value.stdout = json.dumps(items).encode()

    def test_query_excludes_simulators_ipads_and_other_platforms(self):
        target = phone(modelCode="", modelName="iPhone 16")
        self.devices(target, phone("sim", simulator=True),
                     phone("tablet", modelCode="iPad16,3"),
                     phone("other", platform="com.apple.platform.macosx"))
        self.assertEqual(device.query_phones(), [target])
        self.assertEqual(self.run.call_args.args[0][:3], ["xcrun", "xcdevice", "list"])

    def test_select_only_available_iphone_across_transports(self):
        for interface in ("network", "wifi", "usb"):
            for others in ([], [phone("offline", available=False, interface="usb")]):
                with self.subTest(interface=interface, offline=bool(others)):
                    self.devices(*others, phone(interface=interface))
                    self.assertEqual(device.inspect_phone(), "target")

    def test_same_iphone_on_two_transports(self):
        self.devices(phone(), phone(interface="usb"))
        self.assertEqual(device.inspect_phone(), "target")

    def test_reject_ambiguous_or_missing_target(self):
        for label, entries in {
            "empty": [],
            "offline": [phone(available=False)],
            "unidentified": [phone("", interface="usb")],
            "missing identity": [phone(None)],
            "unknown availability": [phone(available=None)],
            "two phones": [phone("first"), phone("second", interface="usb")],
        }.items():
            with self.subTest(label=label):
                self.devices(*entries)
                with self.assertRaises(ValueError):
                    device.inspect_phone()


if __name__ == "__main__":
    unittest.main()
