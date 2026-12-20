"""Offline tests for both CLI modes. Never runs codesign or shortcuts."""
import contextlib
import io
import json
import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

if __package__:
    from . import draft
else:
    import draft


TEAM = "ABCDEFGHIJ"
PERSONAL = f"{draft.BUNDLE}.{TEAM}"


class IdentityTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.out = self.root / "out"
        version = patch.object(draft, "client_version", return_value="1234")
        command = patch.object(subprocess, "run", side_effect=AssertionError("unexpected command"))
        self.addCleanup(version.stop)
        self.addCleanup(command.stop)
        version.start()
        self.command = command.start()

    def generate(self, *args):
        with contextlib.redirect_stdout(io.StringIO()):
            draft.main([*args, "--out", str(self.out)])
        return plistlib.loads((self.out / "存到灵感库.unsigned.shortcut").read_bytes())

    def check_actions(self, workflow, bundle):
        self.assertEqual(workflow["WFWorkflowIcon"]["WFWorkflowIconGlyphNumber"], 59511)
        first, last = workflow["WFWorkflowActions"]
        self.assertEqual(first["WFWorkflowActionIdentifier"], "is.workflow.actions.getclipboard")
        self.assertEqual(last["WFWorkflowActionIdentifier"], bundle + ".SaveAndSendInspirationIntent")
        params = last["WFWorkflowActionParameters"]
        self.assertEqual(params["AppIntentDescriptor"], {
            "TeamIdentifier": TEAM, "BundleIdentifier": bundle,
            "Name": "灵感库", "AppIntentIdentifier": "SaveAndSendInspirationIntent",
        })
        ref = params["text"]["Value"]["attachmentsByRange"]["{0, 1}"]
        self.assertEqual(ref["Type"], "ActionOutput")
        self.assertEqual(ref["OutputUUID"], first["WFWorkflowActionParameters"]["UUID"])

    def fake_app(self, bundle, signed_team=TEAM, foreground=False):
        app = self.root / "Runner.app"
        metadata = app / "Metadata.appintents"
        metadata.mkdir(parents=True)
        (app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": bundle, "CFBundleDisplayName": "灵感库",
        }))
        action = {
            "identifier": draft.INTENT, "isDiscoverable": True, "openAppWhenRun": foreground,
            "parameters": [{"name": "text", "isInput": True, "isOptional": True,
                            "valueType": {"primitive": {"wrapper": {"typeIdentifier": 0}}}}],
        }
        (metadata / "extract.actionsdata").write_text(json.dumps({"actions": {draft.INTENT: action}}))
        self.command.side_effect = None
        self.command.return_value = subprocess.CompletedProcess(
            [], 0, stderr=f"Identifier={bundle}\nTeamIdentifier={signed_team}\n")
        return str(app)

    def test_original_app(self):
        self.check_actions(self.generate(self.fake_app(draft.BUNDLE)), draft.BUNDLE)
        self.command.assert_called_once()

    def test_personal_app(self):
        self.check_actions(self.generate(self.fake_app(PERSONAL)), PERSONAL)
        self.command.assert_called_once()

    def test_wrong_team_in_signature(self):
        with self.assertRaisesRegex(ValueError, "后缀"):
            draft.make_template(Path(self.fake_app(PERSONAL, "ZZZZZZZZZZ")))

    def test_no_foreground_action(self):
        with self.assertRaisesRegex(ValueError, "后台"):
            draft.make_template(Path(self.fake_app(PERSONAL, foreground=True)))

    def test_ids_only_default_unsigned(self):
        args = ["--team", TEAM, "--bundle", PERSONAL]
        self.check_actions(self.generate(*args), PERSONAL)
        self.assertFalse((self.out / "存到灵感库.shortcut").exists())
        with self.assertRaisesRegex(SystemExit, "已存在"):
            self.generate(*args)
        self.command.assert_not_called()

    def test_invalid_request_never_signs(self):
        for args in ([], ["--team", TEAM], ["--bundle", PERSONAL],
                     ["Runner.app", "--bundle", PERSONAL, "--team", TEAM],
                     ["--team", TEAM.lower(), "--bundle", draft.BUNDLE],
                     ["--team", TEAM, "--bundle", PERSONAL + ".Control"],
                     ["--team", TEAM, "--bundle", "another.app." + TEAM],
                     ["--team", TEAM, "--bundle", PERSONAL, "--sig"]):
            with self.subTest(args=args), contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit):
                    self.generate(*args)
        self.command.assert_not_called()
        self.assertFalse(self.out.exists())

    def test_explicit_sign_invocation(self):
        def simulate_sign(cmd, check):
            self.assertEqual(cmd[:4], ["/usr/bin/shortcuts", "sign", "--mode", "anyone"])
            self.assertTrue(check)
            Path(cmd[cmd.index("--output") + 1]).write_bytes(b"AEA1mock")
        self.command.side_effect = simulate_sign
        self.check_actions(self.generate("--team", TEAM, "--bundle", draft.BUNDLE, "--sign"), draft.BUNDLE)
        self.command.assert_called_once()


if __name__ == "__main__":
    unittest.main()
