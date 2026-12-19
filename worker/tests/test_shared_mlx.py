"""Install layout without downloads or a real user's model directory."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import models


class SharedMLX(unittest.TestCase):
    def test_install_reuses_one_env_and_preserves_pins(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(models, 'RUNTIME', Path(tmp)), \
                patch.object(models, 'uv_binary', return_value='/test/uv'), patch.object(models, 'run') as run:
            root = Path(tmp)
            exe = root / 'mlx/bin/python'
            exe.parent.mkdir(parents=True)
            exe.touch(mode=0o755)
            models.ensure_python('speech', models.PACKAGES['speech'])
            self.assertEqual(models.interpreter('speech', root), exe)
            self.assertIsNone(models.interpreter('text', root))
            models.ensure_python('vision', models.PACKAGES['vision'])
            self.assertEqual(models.interpreter('text', root), exe)
            self.assertEqual(models.interpreter('vision', root), exe)
            commands = [args[0][0] for args in run.call_args_list]
            install = [cmd for cmd in commands if 'mlx-vlm==0.8.5' in cmd][0]
            self.assertIn('numba==0.68.1', install)
            self.assertIn('--no-cache', install)
            self.assertTrue(any('--no-deps' in cmd and 'mlx-whisper==0.4.3' in cmd for cmd in commands))

    def test_failed_extra_component_does_not_claim_success(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(models, 'RUNTIME', Path(tmp)), \
                patch.object(models, 'uv_binary', return_value='/test/uv'), \
                patch.object(models, 'run', side_effect=models.SetupError('offline')):
            with self.assertRaises(models.SetupError):
                models.ensure_python('text', models.PACKAGES['text'])
            self.assertFalse((Path(tmp) / 'mlx/.ready-text').exists())

    def test_worker_ignores_absolute_build_machine_path(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(models, 'ROOT', Path(tmp)):
            (Path(tmp) / 'local-runtime.txt').write_text(str(Path(tmp).resolve()))
            self.assertEqual(models.configured_runtime(), Path(tmp).parent / '.runtime')
