"""Windows image text recognition through the system OCR, using a stand-in PowerShell on a Mac."""
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import engine
import material

# The stand-in checks how windows_ocr.ps1 is invoked, then answers with the JSON
# document the real script prints (non-ASCII escaped, as the script does).
POWERSHELL = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
assert args[:6] == ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File',
                    os.environ['EXPECTED_SCRIPT']], args
images = args[6:]
assert images and all(Path(p).is_absolute() and Path(p).is_file() for p in images), images
log = Path(os.environ['CALL_LOG'])
log.write_text(json.dumps((json.loads(log.read_text()) if log.exists() else []) + [images]))
mode = os.environ.get('OCR_MODE', 'ok')
if mode == 'crash':
    sys.exit(3)
if mode == 'language':
    print(json.dumps({'language': False, 'pages': []}))
    sys.exit(0)
pages = []
for index, path in enumerate(images):
    if mode == 'unreadable' and index == 1:
        pages.append({'ok': False})
        continue
    pages.append({'ok': True, 'lines': [
        {'text': '窗 边 布 光 的 三 个 办 法', 'height': 0.09},
        {'text': f'第 {index + 1} 张 图 Step 2 说明', 'height': 0.04},
        {'text': '@作者 小 号', 'height': 0.09},
        {'text': '小 字 备 注', 'height': 0.02},
    ]})
print(json.dumps({'language': True, 'pages': pages}))
'''


class Opener:
    def open(self, request, timeout=None):
        return io.BytesIO(b'\xff\xd8picture')


class WindowsOcrTests(unittest.TestCase):
    def setUp(self):
        location = tempfile.TemporaryDirectory(dir=ROOT / 'tests', prefix='OCR & 测试 ')
        self.addCleanup(location.cleanup)
        self.root = Path(location.name)
        self.shell = self.root / 'powershell.exe'
        self.shell.write_text(POWERSHELL, encoding='utf-8')
        self.shell.chmod(0o700)
        self.log = self.root / 'calls.json'
        env = {k: v for k, v in os.environ.items() if not k.startswith('INSPIRATION_')}
        env.update(INSPIRATION_POWERSHELL=str(self.shell), CALL_LOG=str(self.log),
                   EXPECTED_SCRIPT=str(ROOT / 'windows_ocr.ps1'))
        for context in (patch.dict(os.environ, env, clear=True),
                        patch.object(sys, 'platform', 'win32'),
                        patch.object(tempfile, 'tempdir', str(self.root)),
                        patch('engine.build_opener', return_value=Opener()),
                        patch('material.jpeg', return_value=b'\xff\xd8cover')):
            context.start()
            self.addCleanup(context.stop)
        self.info = {'id': '64f0c0ffee', 'title': '', 'description': '',
                     'shared_url': 'https://xhslink.com/a/abc',
                     'post_images': ['https://sns-img.xhscdn.com/1', 'https://sns-img.xhscdn.com/2'],
                     'http_headers': {'User-Agent': 'test'}}

    def post(self):
        return engine.image_post_markdown('https://www.xiaohongshu.com/discovery/item/64f0c0ffee',
                                          dict(self.info), '', False)

    @unittest.skipUnless(os.name == 'posix', 'POSIX stand-ins only')
    def test_gallery_text_is_recognized_per_image(self):
        _, text = self.post()
        self.assertEqual([len(call) for call in json.loads(self.log.read_text())], [2])
        self.assertIn('### 第 1 张\n\n![第 1 张](../附件/', text)
        self.assertIn('窗边布光的三个办法\n第1张图 Step 2说明', text)
        self.assertIn('### 第 2 张', text)
        self.assertIn('内容类型: "图文"', text)

    @unittest.skipUnless(os.name == 'posix', 'POSIX stand-ins only')
    def test_new_notes_have_no_cover_title_section(self):
        _, text = self.post()
        self.assertNotIn('封面标题', text)

    @unittest.skipUnless(os.name == 'posix', 'POSIX stand-ins only')
    def test_missing_chinese_language_is_explained(self):
        os.environ['OCR_MODE'] = 'language'
        with self.assertRaisesRegex(ValueError, '中文（简体）') as raised:
            self.post()
        message = str(raised.exception)
        self.assertTrue(message.endswith('。') and len(message) < 100, message)

    @unittest.skipUnless(os.name == 'posix', 'POSIX stand-ins only')
    def test_unreadable_image_or_crash_keeps_link_for_retry(self):
        for mode in ('unreadable', 'crash'):
            with self.subTest(mode=mode):
                os.environ['OCR_MODE'] = mode
                with self.assertRaisesRegex(ValueError, '图片文字识别'):
                    self.post()

    def test_powershell_must_be_a_real_program(self):
        script = self.root / 'powershell.cmd'
        script.write_text('untrusted')
        script.chmod(0o700)
        os.environ['INSPIRATION_POWERSHELL'] = str(script)
        with self.assertRaisesRegex(ValueError, 'PowerShell'):
            self.post()

    def test_script_targets_windows_powershell_and_winrt_ocr(self):
        script = (ROOT / 'windows_ocr.ps1').read_text(encoding='utf-8')
        self.assertIn('Windows.Media.Ocr.OcrEngine', script)
        self.assertIn("'zh-Hans-CN'", script)
        self.assertIn('MaxImageDimension', script)


if __name__ == '__main__':
    unittest.main()
