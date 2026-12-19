"""Exercise the Windows adapter on a Mac without installing any Windows tools."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import engine
import process
import windows_audio

# Stand-in binaries are POSIX scripts with .exe suffixes. The recognizer validates
# its entire argv before returning the same JSON shape as whisper.cpp.
MEDIA = r'''#!/usr/bin/env python3
import sys
from pathlib import Path
args = sys.argv[1:]
assert args[args.index('-ar') + 1] == '16000'
assert args[args.index('-ac') + 1] == '1'
assert args[args.index('-c:a') + 1] == 'pcm_s16le'
assert args[args.index('-segment_time') + 1] == '300'
assert args[args.index('-i') + 1] == 'https://example.bilivideo.com/clip'
for n in [0, 1]:
    Path(args[-1] % n).write_bytes(b'fixture')
print('out_time_us=325000000')
'''
WHISPER = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
assert args[:6] == ['-m', os.environ['EXPECTED_MODEL'], '-l', 'zh', '-oj', '-np']
assert len(args) == 14
for n in [0, 1]:
    fname = f'audio-{n:04d}.wav'
    prefix = f'transcript-{n:04d}'
    assert args[6+n*4:10+n*4] == ['-f', fname, '-of', prefix]
    assert Path(fname).is_file()
    text = ['第一段,', '第二段!'][n]
    if n and os.getenv('SKIP_LAST'):
        break
    doc = {'model':{'multilingual': True},'transcription':[{'text':text}]}
    Path(prefix + '.json').write_text(json.dumps(doc, ensure_ascii=False), encoding='utf-8')
'''
METADATA = r'''#!/usr/bin/env python3
import json, sys
args = sys.argv[1:]
assert '--ignore-config' in args and '--no-cache-dir' in args
assert args[args.index('--encoding') + 1] == 'utf-8'
assert args[args.index('--use-extractors') + 1] == 'BiliBili'
print(json.dumps({'title':'合成测试','duration':325,'webpage_url':args[-1],
                  'url':'https://example.bilivideo.com/clip'}))
'''


class WindowsAdapterTests(unittest.TestCase):
    def setUp(self):
        location = tempfile.TemporaryDirectory(dir=ROOT / 'tests', prefix='Tools & 测试 ')
        self.addCleanup(location.cleanup)
        self.root = Path(location.name)
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.model = self.root / 'models' / 'ggml-large-v3-turbo.bin'
        self.model.parent.mkdir()
        self.model.write_bytes(b'test fixture only')
        env = {k: v for k, v in os.environ.items() if not k.startswith('INSPIRATION_')}
        env.update(INSPIRATION_MEDIA_ROOT=location.name, EXPECTED_MODEL=str(self.model))
        for context in (patch.dict(os.environ, env, clear=True),
                        patch.object(sys, 'platform', 'win32'),
                        patch.object(tempfile, 'tempdir', str(self.root))):
            context.start()
            self.addCleanup(context.stop)

    def install(self, name, text):
        path = self.bin / (name + '.exe')
        path.write_text(text, encoding='utf-8')
        path.chmod(0o700)
        return path

    @unittest.skipUnless(os.name == 'posix', 'POSIX stand-ins only')
    def test_media_to_markdown(self):
        self.install('yt-dlp', METADATA)
        self.install('ffmpeg', MEDIA)
        self.install('whisper-cli', WHISPER)
        result = process.process({'url':'https://www.bilibili.com/video/BV1xx411c7mD',
                                  'note':'保留批注 -m example.bin'})
        self.assertEqual(result['status'], 'ready')
        self.assertIn('第一段，第二段！', result['markdown'])
        self.assertIn('本机 Whisper large-v3-turbo（whisper.cpp）', result['markdown'])
        self.assertIn('保留批注 -m example.bin', result['markdown'])
        self.assertFalse(list(self.root.rglob('*.json')))

    @unittest.skipUnless(os.name == 'posix', 'POSIX stand-ins only')
    def test_incomplete_output(self):
        self.install('ffmpeg', MEDIA)
        self.install('whisper-cli', WHISPER)
        with patch.dict(os.environ, SKIP_LAST='1'), self.assertRaisesRegex(ValueError, '完整可读'):
            engine.audio_transcription({'duration':325, 'url':'https://example.bilivideo.com/clip'})

    @unittest.skipUnless(os.name == 'posix', 'POSIX stand-ins only')
    def test_non_speech_audio_never_yields_ready(self):
        self.install('ffmpeg', MEDIA)
        self.install('whisper-cli', WHISPER.replace("['第一段,', '第二段!']", "['[音乐]', '♪']"))
        with self.assertRaisesRegex(ValueError, '没有识别出可用的口播'):
            engine.audio_transcription({'duration':325, 'url':'https://example.bilivideo.com/clip'})

    def test_missing_dependencies(self):
        for name in ('ffmpeg', 'yt-dlp', 'whisper-cli'):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, name):
                engine.executable(name)
        with patch.dict(os.environ, INSPIRATION_WHISPER_MODEL='missing.bin'), \
                self.assertRaisesRegex(ValueError, 'INSPIRATION_WHISPER_MODEL'):
            windows_audio.model_file()

    def test_reject_batch_file_even_if_executable(self):
        script = self.bin / 'not-a-program.cmd'
        script.write_text('untrusted')
        script.chmod(0o700)
        with patch.dict(os.environ, INSPIRATION_WHISPER_CLI=str(script)), \
                self.assertRaisesRegex(ValueError, 'INSPIRATION_WHISPER_CLI'):
            windows_audio.executable('whisper-cli')

    def test_long_recording_budget_and_redacted_diagnostic(self):
        audio = self.root / 'test.wav'
        audio.write_bytes(b'test')
        failure = subprocess.CompletedProcess([], 1, stderr=b'cannot load model C:/PRIVATE/path')
        with patch.object(subprocess, 'run', return_value=failure) as run:
            for count in (1, 4, 12):
                with self.assertRaises(ValueError) as ctx:
                    windows_audio.transcribe([audio] * count, 'test.exe', 'model.bin')
                self.assertNotIn('PRIVATE', str(ctx.exception))
                self.assertEqual(run.call_args.kwargs['timeout'], max(600, count * 450))
        with patch.object(subprocess, 'run', side_effect=subprocess.TimeoutExpired('secret', 600)):
            with self.assertRaisesRegex(ValueError, '超时'):
                windows_audio.transcribe([audio], 'test.exe', 'model.bin')

    def test_q5_override_and_no_shell(self):
        model = self.model.with_name('ggml-large-v3-turbo-q5_0.bin')
        model.write_bytes(b'test')
        cli = self.install('custom cli', 'test')
        audio = self.root / 'audio-0000.wav'
        audio.write_bytes(b'test')
        with patch.dict(os.environ, INSPIRATION_WHISPER_MODEL=str(model),
                        INSPIRATION_WHISPER_CLI=str(cli)):
            self.assertEqual(windows_audio.model_file(), model)
            self.assertEqual(engine.executable('whisper-cli'), str(cli))
        with patch.object(subprocess, 'run', return_value=subprocess.CompletedProcess([], 1)) as run, \
                self.assertRaisesRegex(ValueError, '本机转写失败'):
            windows_audio.transcribe([audio], str(cli), model)
        self.assertIs(run.call_args.kwargs['shell'], False)
        arg = run.call_args.args[0][2]
        if os.name == 'nt' and not str(model).isascii():
            self.assertRegex(arg, r'^model-[0-9a-f]{32}\.bin$')
            self.assertFalse((audio.parent / arg).exists())
            self.assertEqual(model.read_bytes(), b'test')
        else:
            self.assertEqual(arg, str(model))

    def test_reject_english_model_or_invalid_output(self):
        path = self.root / 'transcript.json'
        path.write_text(json.dumps({'model':{'multilingual':False},'transcription':[]}))
        with self.assertRaisesRegex(ValueError, '英语'):
            windows_audio._texts(path)
        path.write_text('not json')
        with self.assertRaisesRegex(ValueError, 'JSON'):
            windows_audio._texts(path)


if __name__ == '__main__':
    unittest.main()
