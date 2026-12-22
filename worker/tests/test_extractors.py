"""Offline reproductions of the mobile short-link and publisher-field cases."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import engine
import sources


class ExtractorTests(unittest.TestCase):
    def test_mobile_bilibili_part_survives_without_tracking_or_relays(self):
        url = 'https://m.bilibili.com/video/BV1test/?share_session_id=abc&p=3&mid=example'
        expected = 'https://www.bilibili.com/video/BV1test/?p=3'
        item = {'title': '完整原始标题', 'description': '第一行\n第二行',
                'thumbnail': 'http://i0.hdslb.com/sample.jpg',
                'formats': [{'url': '//up.bilivideo.com/audio', 'vcodec': 'none'},
                            {'url': 'https://untrusted.example/audio', 'vcodec': 'none'},
                            {'url': 'https://up.bilivideo.com/video', 'vcodec': 'avc'}]}
        reply = subprocess.CompletedProcess([], 0, json.dumps(item))
        with patch('engine.executable', return_value='yt-dlp'), \
                patch('engine.subprocess.run', return_value=reply) as command:
            info = engine.extract_metadata(url)
        self.assertEqual(command.call_args.args[0][-1], expected)
        self.assertEqual(info['webpage_url'], expected)
        self.assertEqual(info['original_title'], item['title'])
        self.assertEqual(info['description'], item['description'])
        self.assertEqual(info['thumbnail'], 'https://i0.hdslb.com/sample.jpg')
        self.assertEqual([f['url'] for f in info['formats']],
                         ['https://up.bilivideo.com/audio', 'https://up.bilivideo.com/video'])

    def test_bilibili_canonicalization_keeps_existing_host_checks(self):
        for url in ('https://m.bilibili.com.evil.test/video/BVabc',
                    'https://m.bilibili.com/video/BVabc?p=bad',
                    'https://b23.tv/abc', 'https://www.douyin.com/video/124'):
            with self.subTest(url=url), self.assertRaises(ValueError):
                sources.bilibili_player_url(url)
        self.assertEqual(sources.bilibili_player_url('https://m.bilibili.com/video/av123?mid=a'),
                         'https://www.bilibili.com/video/av123')

    def test_switches_audio_stream_before_transcribing_and_discards_partial_wavs(self):
        def run(args, **kwargs):
            self.assertIn('-request_size', args)
            high = args[args.index('-i') + 1].endswith('/high')
            Path(args[-1] % int(high)).write_bytes(b'partial' if high else b'complete')
            if high:
                raise subprocess.CalledProcessError(1, args)
            return subprocess.CompletedProcess(args, 0, b'out_time_us=120000000\n')

        def transcribe(segments, *args):
            self.assertEqual([x.read_bytes() for x in segments], [b'complete'])
            return ['音轨已完整取得。']

        info = {'webpage_url': 'https://www.bilibili.com/video/BVabc', 'duration': 120,
                'formats': [{'url': 'https://upos.bilivideo.com/' + quality, 'vcodec': 'none',
                             'acodec': 'aac', 'downloader_options': {'http_chunk_size': 1}}
                            for quality in ('low', 'high')]}
        with tempfile.TemporaryDirectory() as temporary, \
                patch('engine.sys.platform', 'darwin'), \
                patch('engine.preview_runtime', return_value=Path(temporary)), \
                patch('engine.executable', return_value='ffmpeg'), \
                patch('engine.subprocess.run', side_effect=run) as ffmpeg, \
                patch('engine.local_whisper', side_effect=transcribe) as model:
            folder = Path(temporary) / 'whisper-model'
            folder.mkdir()
            for name in ('config.json', 'weights.safetensors'):
                (folder / name).touch()
            cues, _ = engine.audio_transcription(info)
        self.assertEqual(cues, ['音轨已完整取得。'])
        self.assertEqual(ffmpeg.call_count, 2)
        self.assertEqual(model.call_count, 1)

    @staticmethod
    def materialize(url, marker, state):
        with patch('engine.build_opener') as make:
            page = make.return_value.open.return_value.__enter__.return_value
            page.geturl.return_value = url
            page.read.return_value = ('window.' + marker + '=' + json.dumps(state) + '</script>').encode()
            return engine.extract_metadata(url)

    def test_douyin_copied_caption_and_independent_title(self):
        copied = '这段是一整段发布文案。\n\n第二段写在这里。'
        item = {'gid': '23', 'title': copied, 'abstract': copied + ' #话题',
                'cover_image_url': 'https://p1-sign.douyinpic.com/picture',
                'video_model': json.dumps({'video_duration': 30, 'video_list': [
                    {'main_url': 'https://media.douyinvod.com/clip'}]})}
        state = {'data': {'storeState': {'detail': {'videoData': {'result': item}}}}}
        url = 'https://www.douyin.com/video/23'
        info = self.materialize(url, '_SSR_DATA', state)
        self.assertEqual(info['original_title'], copied)
        _, md = engine.markdown(url, dict(info, thumbnail=''), ['转写。'], '字幕', '', '手动分享')
        self.assertNotIn('## 发布标题', md)  # Do not repeat the whole post.
        self.assertEqual(info['description'], item['abstract'])
        self.assertEqual(info['thumbnail'], item['cover_image_url'])
        item['item_title'] = '原来的作品标题'
        item['cover_image_url'] = 'https://douyinpic.com.evil.test/cover'
        info = self.materialize(url, '_SSR_DATA', state)
        self.assertEqual(info['original_title'], item['item_title'])
        self.assertEqual(info['thumbnail'], '')
        item.pop('item_title')
        item['title'] = '作者写的标题'
        self.assertEqual(self.materialize(url, '_SSR_DATA', state)['original_title'], item['title'])

    def test_repeated_platform_title_survives_without_a_model(self):
        url = 'https://www.douyin.com/video/23'
        item = {'gid': '23', 'video_model': json.dumps({'video_list': [
            {'main_url': 'https://media.douyinvod.com/clip'}]})}
        state = {'data': {'storeState': {'detail': {'videoData': {'result': item}}}}}
        short = '从窗边 和 AI 交流'
        long = short + ' 以前每次调整位置都费半天时间，我找到了新方法。' + '\n\n接着演示工具。' * 8
        for raw, expected, source in [(short, short, '原发布标题'),
                                      (long, short, '平台标题摘录')]:
            with self.subTest(source=source):
                item.update(title=raw, abstract=raw+' #工具 #演示')
                info = self.materialize(url, '_SSR_DATA', state)
                self.assertEqual(info['original_title'], raw)
                with patch.dict('os.environ', {'INSPIRATION_TEXT_MODEL': ''}):
                    name, md = engine.markdown(url, info, ['完整转写。'], '字幕', '', '手动分享')
                self.assertEqual(name, expected)
                self.assertIn('标题来源: "' + source + '"', md)
                self.assertIn('原视频标题: ' + json.dumps(raw, ensure_ascii=False), md)
                self.assertIn('## 发布文案\n\n' + item['abstract'], md)
                if source == '平台标题摘录':
                    self.assertNotIn('## 发布标题', md)
        # A true standalone item_title wins even if it repeats the caption.
        item.update(item_title='这是独立标题', abstract='这是独立标题 #工具')
        with patch('material.digest', return_value=('模型改写', '', [], True)):
            info = self.materialize(url, '_SSR_DATA', state)
            name, md = engine.markdown(url, info, ['正文'], '字幕', '', '手动分享')
        self.assertEqual(name, item['item_title'])
        self.assertIn('## 发布标题\n\n这是独立标题', md)

    def test_generated_title_is_not_an_original(self):
        self.assertEqual(engine._original_title({'title': 'BiliBili video #abc', 'fulltitle': ''}), '')
        self.assertEqual(engine._original_title({'title': 'Untitled', 'fulltitle': 'Untitled'}), 'Untitled')

    def test_xiaohongshu_cover_selection_does_not_reorder_images(self):
        note = {'noteId': 'abc', 'type': 'normal', 'title': '图文原题', 'desc': '正文',
                'cover': {'fileId': 'b'}, 'imageList': [
                    {'fileId': 'a', 'url': 'http://sns.xhscdn.com/first'},
                    {'fileId': 'b', 'urlDefault': 'https://sns.xhscdn.com/second'}]}
        url = 'https://www.xiaohongshu.com/discovery/item/abc'
        for state in ({'noteData': {'data': {'noteData': note}}},
                      {'note': {'noteDetailMap': {'abc': {'note': note}}}}):
            info = self.materialize(url, '__INITIAL_STATE__', state)
            self.assertEqual(info['post_images'], ['https://sns.xhscdn.com/first',
                                                   'https://sns.xhscdn.com/second'])
            self.assertEqual(info['thumbnail'], info['post_images'][1])
            self.assertEqual(info['original_title'], note['title'])
            self.assertEqual(info['description'], note['desc'])

    def test_xiaohongshu_video_cover_and_backup_media(self):
        note = {'noteId': 'abc', 'type': 'video', 'title': '', 'desc': '发布文案',
                'imageList': [{'infoList': [{'url': 'https://sns.xhscdn.com/first'}]}],
                'video': {'media': {'video': {'duration': 40}, 'stream': {'h264': [
                    {'masterUrl': 'https://bad.test/video',
                     'backupUrls': ['http://sns.xhscdn.com/clip']}]}}}}
        info = self.materialize('https://www.xiaohongshu.com/explore/abc', '__INITIAL_STATE__',
                                {'noteData': {'data': {'noteData': note}}})
        self.assertEqual(info['thumbnail'], 'https://sns.xhscdn.com/first')
        self.assertEqual(info['url'], 'https://sns.xhscdn.com/clip')
        self.assertEqual(info['original_title'], '')

    def test_douyin_note_image_post(self):
        url = 'https://www.douyin.com/note/987654'
        item = {'gid': '987654', 'item_title': '抖音图文测试', 'desc': '文案说明',
                'media_user': {'screen_name': '某作者'},
                'images': [{'url_list': ['https://p1.douyinpic.com/a.jpg']},
                           {'url_list': ['https://evil.test/skip.jpg', 'http://p2.bytecdn.cn/b.jpg']}]}
        state = {'data': {'storeState': {'detail': {'videoData': {'result': item}}}}}
        info = self.materialize(url, '_SSR_DATA', state)
        self.assertEqual(info['webpage_url'], url)
        self.assertEqual(info['post_images'], [
            'https://p1.douyinpic.com/a.jpg',
            'https://p2.bytecdn.cn/b.jpg',
        ])
        self.assertEqual(info['thumbnail'], 'https://p1.douyinpic.com/a.jpg')
        self.assertEqual(info['uploader'], '某作者')


if __name__ == '__main__':
    unittest.main()
