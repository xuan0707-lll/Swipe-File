"""Run with python3 -m unittest discover -s tool -p test_offline_manual.py."""
import base64
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from urllib.parse import unquote

from lxml import html

import offline_manual as manual


class OfflineManualTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        icon = (manual.ROOT / manual.ICON).read_bytes()
        mock = patch.object(manual, 'ROOT', self.root)
        mock.start()
        self.addCleanup(mock.stop)
        self.write(manual.ICON, icon)
        self.write('app/pubspec.yaml', 'version: 1.2.3+45')
        self.write('docs/images/extension-import.png', icon)
        self.write('docs/使用说明.md', '''# 使用教程

1.2.3 预览版（构建 45）

## 历史收藏

<p><a href="images/extension-import.png"><img alt="选择作品" src="images/extension-import.png"></a></p>

[安装说明](../INSTALL.md#选择安装包)
''')
        self.write('INSTALL.md', '# 安装说明\n\n## 选择安装包')
        self.write('browser/README.md', '# 浏览器扩展')
        self.write('CHANGELOG.md', '# 更新说明\n\n## 1.2.3 预览版 · 构建 45')
        self.write('README.md', '''# 项目介绍

<details>
<summary>查看详情</summary>

[历史收藏](docs/使用说明.md#历史收藏)

</details>''')

    def write(self, path, data):
        dest = self.root / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data.encode('utf-8') if isinstance(data, str) else data)

    def test_keyboard_shortcuts_keep_version_label(self):
        self.write('README.md', '# 项目介绍\n\n按 **Ctrl + Shift + Y** 收藏当前作品。')
        page = html.fromstring(manual.render())
        self.assertIn('1.2.3 · 构建 45', page.findtext('.//title'))
        self.assertIn('1.2.3 · 构建 45', page.findtext('.//header//small'))
        self.assertEqual(page.xpath('//strong[@class="shortcut"]/text()'), ['Ctrl + Shift + Y'])

    def test_sections_images_and_local_navigation(self):
        page = html.fromstring(manual.render())
        self.assertEqual(len(page.xpath('//section')), len(manual.PAGES))
        self.assertFalse(page.xpath('//script|//iframe|//object|//link'))
        self.assertIn('#guide-历史收藏', map(unquote, page.xpath('//details//a/@href')))
        self.assertIn('#install-选择安装包', map(unquote, page.xpath('//main//a/@href')))
        self.assertTrue(page.xpath('//a[contains(@class, "pair")]'))
        self.assertTrue(page.xpath('//a[@class="close"]'))
        images = page.xpath('//main//img')
        self.assertTrue(images)
        for img in images:
            self.assertTrue(img.get('alt').strip())
            prefix, data = img.get('src').split(',', 1)
            self.assertEqual(prefix, 'data:image/png;base64')
            self.assertEqual(base64.b64decode(data, validate=True),
                             (self.root / 'docs/images/extension-import.png').read_bytes())
        ids = page.xpath('//@id')
        self.assertEqual(len(ids), len(set(ids)))
        for url in page.xpath('//a/@href'):
            self.assertTrue(url.startswith('#'), url)
            self.assertIn(unquote(url[1:]), ids)

    def test_stale_changelog_or_guide_blocks_build(self):
        for name, text in (
            ('CHANGELOG.md', '## 1.2.3 · 构建 450\n\n## 1.2.3 · 构建 45'),
            ('docs/使用说明.md', '# 使用教程\n\n1.2.30 预览版（构建 45）'),
        ):
            with self.subTest(name=name):
                original = (self.root / name).read_bytes()
                self.write(name, text)
                with self.assertRaisesRegex(ValueError, 'version review'):
                    manual.render()
                self.write(name, original)

    def test_broken_anchor_and_duplicate_heading_block_build(self):
        self.write('INSTALL.md', '# 安装说明\n\n## 其他入口')
        with self.assertRaisesRegex(ValueError, 'Missing heading'):
            manual.render()
        self.write('INSTALL.md', '# 安装说明\n\n## 选择安装包\n\n## 选择安装包')
        with self.assertRaisesRegex(ValueError, 'Duplicate heading'):
            manual.render()

    def test_missing_or_invalid_png_blocks_build(self):
        image = self.root / 'docs/images/extension-import.png'
        image.unlink()
        with self.assertRaises(FileNotFoundError):
            manual.render()
        image.write_bytes(b'not an image')
        with self.assertRaisesRegex(ValueError, 'Invalid PNG'):
            manual.render()

    def test_unexpected_links_and_private_files_block_build(self):
        for text in ('[错误地址](javascript:void)', '![不在配图目录内](app/pubspec.yaml)',
                     '![外部图片](https://example.com/photo.png)'):
            with self.subTest(text=text):
                self.write('README.md', '# 项目介绍\n\n' + text)
                with self.assertRaises(ValueError):
                    manual.render()
