"""Generated Markdown follows the shared note format definition."""
import json
import os
from pathlib import Path
import re
import sys
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import engine
import material

URL = 'https://www.bilibili.com/video/BV1xx411c7mD'


def definition():
    return json.loads((ROOT / 'note_format.json').read_text(encoding='utf-8'))


def generate(info, intent='想学这个开场。', cues=None):
    ocr = [sys.executable, '-c', 'import json; print(json.dumps([["封面上的字"]], ensure_ascii=False))']
    summary = ('自拟标题', '这条视频讲了如何布光。', ['先看光线方向。', '再调整机位。'])
    with patch.dict(os.environ, {'INSPIRATION_TEXT_MODEL': '/models/text'}), \
            patch('material._semantic', return_value=summary), \
            patch('material.get_bytes', return_value=b'image'), \
            patch('material.jpeg', return_value=b'\xff\xd8cover'), \
            patch('engine.ocr_command', return_value=ocr), \
            patch.object(material.sys, 'platform', 'darwin'):
        return engine.markdown(URL, info, cues if cues is not None else [
            '大家好，今天讲布光。'], '字幕', intent, '手动分享')


def headings(text):
    return re.findall(r'^## (.+)$', text, re.M)


class NoteFormatTests(unittest.TestCase):
    def setUp(self):
        self.info = {'title': '窗边布光的三个办法', 'description': '一段发布文案。',
                     'id': 'BV1xx411c7mD', 'thumbnail': 'https://i0.hdslb.com/cover.jpg'}

    def test_sections_use_canonical_names_in_defined_order(self):
        spec = definition()
        names = {item['id']: item['name'] for item in spec['sections']}
        _, text = generate(dict(self.info))
        found = headings(text)
        self.assertTrue(found)
        canonical = [names[key] for key in spec['order'] if key in names]
        for name in found:
            self.assertIn(name, canonical)
        rank = [canonical.index(name) for name in found]
        self.assertEqual(rank, sorted(rank))
        for key in ('remark', 'transcript', 'summary', 'outline', 'publish_title', 'caption'):
            self.assertIn(names[key], found)
        self.assertNotIn(names['cover_title'], found)

    def test_legacy_names_never_generated(self):
        legacy = {old for item in definition()['sections'] for old in item.get('legacy', [])}
        self.assertIn('视频口播全文', legacy)
        self.assertIn('我想怎么用', legacy)
        _, text = generate(dict(self.info))
        self.assertFalse(legacy & set(headings(text)))

    def test_cover_and_publish_info_come_first(self):
        _, text = generate(dict(self.info))
        body = text.split('\n---\n', 1)[1].lstrip()
        self.assertTrue(body.startswith('![视频封面](../附件/'), body[:80])
        self.assertEqual(headings(text), ['我的备注', '发布标题', '发布文案',
                                          '视频文案转写', '概要', '大纲'])
        self.assertNotIn('封面标题', text)

    def assert_no_original_title(self, title, description):
        info = dict(self.info, title=title, description=description)
        name, text = generate(info)
        self.assertEqual(name, '自拟标题')
        self.assertIn('原视频标题: ""', text)
        self.assertIn('标题来源: "正文概括"', text)
        self.assertNotIn('## 发布标题', text)
        self.assertIn('## 发布文案\n\n' + description.strip(), text)

    def test_douyin_caption_as_title_is_not_an_original(self):
        caption = ('今天带大家看看我家阳台的改造过程，从选材到布置花了整整两个月，'
                   '中间踩了不少坑。') * 6
        self.assertGreater(len(caption), 200)
        self.assert_no_original_title(caption, caption + ' #阳台改造 #家居')

    def test_overlong_title_is_not_an_original(self):
        self.assert_no_original_title('很长的标题' * 20, '一段完全不同的发布文案。')

    def test_hashtag_stuffed_title_is_not_an_original(self):
        self.assert_no_original_title('周末穿搭 #穿搭 #ootd #日常 #通勤', '分享一套通勤穿搭。')
        self.assert_no_original_title('#旅行 #vlog #海边', '海边的一天。')

    def test_title_repeating_caption_is_not_an_original(self):
        self.assert_no_original_title('分享一套通勤穿搭', '分享一套通勤穿搭 #穿搭')

    def test_independent_title_is_kept(self):
        info = dict(self.info, title='#挑战 三分钟学会窗边布光', description='一段发布文案。')
        name, text = generate(info)
        self.assertEqual(name, '#挑战 三分钟学会窗边布光')
        self.assertIn('标题来源: "原发布标题"', text)
        self.assertIn('## 发布标题\n\n#挑战 三分钟学会窗边布光', text)

    def test_mac_bundle_includes_definition(self):
        script = (ROOT.parent / 'tool' / 'mac' / 'build.sh').read_text(encoding='utf-8')
        files = re.search(r'^for file in (.+); do$', script, re.M)[1].split()
        self.assertIn('note_format.json', files)
        self.assertIn('note_format.py', files)


if __name__ == '__main__':
    unittest.main()
