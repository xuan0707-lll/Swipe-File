"""Offline speech errors and multilingual boundaries without requiring MLX."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import MagicMock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import engine
import models


class SpeechRuntimeTests(unittest.TestCase):
    def test_mac_weights_alone_do_not_trigger_an_offline_uv_run(self):
        with patch.object(engine.sys, 'platform', 'darwin'), \
                patch.dict(engine.os.environ, {'INSPIRATION_MLX_PYTHON': ''}), \
                patch.object(models, 'interpreter', return_value=None), \
                patch.object(engine, 'executable', side_effect=AssertionError), \
                self.assertRaisesRegex(ValueError, '组件未就绪.*本地模型.*。$'):
            engine.mlx_command('mlx-whisper', 'transcribe_mlx.py')

    def test_failed_process_never_exposes_input_or_local_paths(self):
        with patch.object(engine, 'mlx_command', return_value=['python']), \
                patch.object(subprocess, 'run', side_effect=subprocess.CalledProcessError(1, ['private'])), \
                self.assertRaisesRegex(ValueError, '语音转写.*本地模型.*。$') as failure:
            engine.local_whisper([], 'private', {})
        self.assertNotIn('private', str(failure.exception))

    def test_language_change_and_short_tail(self):
        mock = MagicMock()
        with patch.dict(sys.modules, {k: mock for k in ('mlx', 'mlx.core', 'mlx_whisper', 'numpy')}):
            spec = importlib.util.spec_from_file_location('speech', ROOT / 'transcribe_mlx.py')
            speech = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(speech)
        with patch.object(speech, 'identify', side_effect=['en', 'en', 'zh', 'zh']):
            spans = list(speech.language_spans(range(122 * 16000), 'model', None))
        self.assertEqual([(len(s) // 16000, lang) for s, lang in spans], [(60, 'en'), (62, 'zh')])
        loop = 'I think ' * 20
        self.assertTrue(speech.looping(loop))
        self.assertFalse(speech.looping('我想我想，这个主意还不错。'))
        mock.transcribe.side_effect = [
            {'text': loop, 'segments': [{'text': loop}]},
            {'text': 'I think so.', 'segments': [{'text': 'I think so.'}]},
        ]
        self.assertEqual(speech.decode([], 'model', 'en', ''), ['I think so.'])
        self.assertFalse(mock.transcribe.call_args.kwargs['condition_on_previous_text'])
