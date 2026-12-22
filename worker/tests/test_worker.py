"""Local contract tests. Network and model calls are not required."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from urllib.request import Request

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import engine
import process
from sources import checked_share_url, checked_media_url, ShareRedirects


BILI = 'https://www.bilibili.com/video/BV1xx411c7mD?p=2'


def invoke(payload, *flags):
    with tempfile.TemporaryDirectory() as workspace:
        result = subprocess.run(
            [sys.executable, '-B', str(ROOT / 'process.py'), *flags],
            input=payload if isinstance(payload, bytes) else json.dumps(payload, ensure_ascii=False).encode(),
            capture_output=True, cwd=workspace, check=True, timeout=8)
        assert not list(Path(workspace).iterdir())
        assert not result.stderr, result.stderr
        assert len(result.stdout.splitlines()) == 1
        return json.loads(result.stdout)


class ContractTests(unittest.TestCase):
    def test_fixture_cli(self):
        reply = invoke({'url': BILI, 'note': '标记窗口的位置。'}, '--fixture')
        self.assertEqual(set(reply), {'status', 'title', 'markdown'})
        self.assertEqual(reply['status'], 'ready')
        self.assertIn(BILI, reply['markdown'])
        self.assertIn('## 视频文案转写\n\n窗外下起雨的时候，街上的谈话声', reply['markdown'])
        self.assertIn('## 我的备注\n\n标记窗口的位置。', reply['markdown'])
        self.assertNotIn('\n# ' + reply['title'], reply['markdown'])

    def test_all_platforms(self):
        for url, name in [('https://v.douyin.com/abc123/', '抖音'),
                          ('https://xhslink.com/a/AA0123', '小红书'),
                          ('https://b23.tv/abc', 'B 站')]:
            with self.subTest(url=url):
                reply = invoke({'url': url}, '--fixture', str(process.SAMPLE))
                self.assertIn(f'平台: "{name}"', reply['markdown'])
                self.assertNotIn('我的备注', reply['markdown'])

    def test_invalid_inputs_never_reflected(self):
        for message in (b'{', b'\xff', b' ' * 65537, ['not a map'], {'url': None},
                        {'url': BILI, 'note': ['x']}, {'url': BILI, 'fixture': 'private_file'}):
            response = invoke(message)
            self.assertEqual(set(response), {'status', 'message'})
            self.assertEqual(response['status'], 'retry')
            self.assertNotIn('private_file', response['message'])

    def test_refuse_unknown_urls(self):
        for url in ('file:///tmp/audio.wav', 'https://example.org/video/1',
                    'https://127.0.0.1', 'https://b23.tv@127.0.0.1/clip',
                    'https://b23.tv:8080/abc', 'https://b23.tv.evil.example/abc',
                    'https://v.douyin.com/../abc', 'https://www.bilibili.com/',
                    'https://www.douyin.com:443/video/5', 'http://www.douyin.com/video/5',
                    'https://b23.tv/abc\nX:foo', 'https://example.bilibili.com/video/BV111'):
            with self.subTest(url=url), self.assertRaises(ValueError):
                checked_share_url(url)

    def test_canonical_and_redirects(self):
        self.assertEqual(checked_share_url('https://www.douyin.com/?modal_id=123456'),
                         'https://www.douyin.com/video/123456')
        self.assertEqual(checked_media_url('//example.bilivideo.com/sub'),
                         'https://example.bilivideo.com/sub')
        self.assertEqual(
            checked_media_url('https://xy183x243x189x254xy.mcdn.bilivideo.cn:8082/v1/audio.m4s'),
            'https://xy183x243x189x254xy.mcdn.bilivideo.cn:8082/v1/audio.m4s',
        )
        self.assertEqual(
            checked_media_url('https://xy116x196x140x22xy.edge.mountaintoys.cn:8082/v1/audio.m4s'),
            'https://xy116x196x140x22xy.edge.mountaintoys.cn:8082/v1/audio.m4s',
        )
        for bad in ('https://media.xhscdn.com.evil.example/sub',
                    'https://xy116x196x140x22xy.edge.mountaintoys.cn.evil.example:8082/a',
                    'https://up.bilivideo.com:22/audio',
                    'https://user@xy183x243x189x254xy.mcdn.bilivideo.cn:8082/a',
                    'https://media.douyinvod.com:8082/audio'):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                checked_media_url(bad)
        with self.assertRaises(ValueError):
            ShareRedirects().redirect_request(Request('https://b23.tv/abc'), None,
                                               302, 'Found', {}, 'https://v.douyin.com/foo')

    def test_same_platform_redirects_preserve_share_parameters_over_https(self):
        xhs = 'http://xhslink.com/a/AS_ab12'
        self.assertEqual(checked_share_url(xhs), 'https://xhslink.com/a/AS_ab12')
        for origin, target in [
            ('https://b23.tv/abcd', 'http://www.bilibili.com/video/av12345/?p=2'),
            ('https://b23.tv/abcd', 'https://m.bilibili.com/video/BV1xx411c7mD/?p=3'),
            (checked_share_url(xhs), 'http://www.xiaohongshu.com/discovery/item/abc123?xsec_token=sample'),
            ('https://xhslink.cn/o/a12', 'https://www.xiaohongshu.com/explore/abc123?xsec_token=sample'),
            ('https://v.douyin.com/abc/', 'https://www.iesdouyin.com/share/video/123456/?region=CN'),
        ]:
            with self.subTest(target=target):
                redirect = ShareRedirects().redirect_request(Request(origin), None, 302, 'Found', {}, target)
                self.assertEqual(redirect.full_url, target.replace('http://', 'https://'))
        for target in ['http://www.bilibili.com.evil.test/video/av1', 'http://www.bilibili.com/login',
                       'http://xhslink.com/a/abc', 'http://www.bilibili.com@127.0.0.1/video/av1']:
            with self.subTest(target=target), self.assertRaises(ValueError):
                ShareRedirects().redirect_request(Request('https://b23.tv/abc'), None, 302, 'Found', {}, target)

    def test_subtitles_without_network(self):
        with tempfile.TemporaryDirectory() as directory:
            sample = Path(directory) / 'offline.json'
            sample.write_text(json.dumps({'post_images': ['https://bad.example'],
                'url': 'https://bad.example', 'subtitles': {'zh': [{'ext': 'vtt',
                'url': 'https://bad.example'}]}}), encoding='utf-8')
            with patch('engine.get_bytes', side_effect=AssertionError), \
                 patch('engine.audio_transcription', side_effect=AssertionError), \
                 patch('engine.image_post_markdown', side_effect=AssertionError), \
                 self.assertRaises(ValueError):
                process.process({'url': BILI}, sample)

    def test_automatic_subtitles_before_audio(self):
        subtitles = {'automatic_captions': {'ai-zh': [{'ext': 'json', 'data':
            json.dumps({'body': [{'content': '清晨。'}, {'content': '清晨。'}]})}]}}
        with patch('engine.extract_metadata', return_value=subtitles), \
             patch('engine.audio_transcription', side_effect=AssertionError):
            reply = process.process({'url': BILI})
        self.assertIn('平台字幕（ai-zh）', reply['markdown'])
        self.assertNotIn('清晨。清晨。', reply['markdown'])

    def test_no_subtitle_falls_back_to_local_audio(self):
        with patch('engine.extract_metadata', return_value={'title': '测试'}), \
             patch('engine.audio_transcription', return_value=(['今天天气很好。'], '本机 Whisper')) as call:
            reply = process.process({'url': BILI})
            call.assert_called_once()
        self.assertIn('今天天气很好。', reply['markdown'])
        self.assertIn('本机 Whisper', reply['markdown'])

    @staticmethod
    def track(*cues):
        return {'ext': 'json', 'data': json.dumps({'body': [{'content': cue} for cue in cues]})}

    def test_effect_only_or_broken_tracks_fall_back_to_audio(self):
        for cue in ['…', '♪', '[音乐]', '【无字幕】', '（掌声）[Music]', '123', '---', '']:
            meta = {'duration': 120, 'subtitles': {'zh': [
                None, {'ext': 'json', 'data': '{"body":[null]}'}, self.track(cue)]}}
            with self.subTest(cue=cue), patch('engine.extract_metadata', return_value=meta), \
                    patch('engine.audio_transcription', return_value=(['真正的口播。'], '本机 Whisper')) as audio:
                reply = process.process({'url': BILI})
                audio.assert_called_once()
                self.assertIn('## 视频文案转写\n\n真正的口播。', reply['markdown'])

    def test_valid_second_track_keeps_short_or_single_captions(self):
        for cue in ['好。', '对', '谢谢！', '音乐是怎样影响我们的？', '这是合并成一行的完整字幕。']:
            meta = {'duration': 120, 'subtitles': {'zh': [self.track('♪')]},
                    'automatic_captions': {'ai-zh': [self.track(cue)]}}
            with self.subTest(cue=cue), patch('engine.extract_metadata', return_value=meta), \
                    patch('engine.audio_transcription', side_effect=AssertionError):
                reply = process.process({'url': BILI})
                self.assertIn('## 视频文案转写\n\n' + cue, reply['markdown'])
        self.assertTrue(engine.has_speech(['123'], 4))
        self.assertTrue(engine.has_speech(['[音乐] 美好的一天。'], 120))

    def test_ocr_dispatch(self):
        with patch('engine.extract_metadata', return_value={'post_images': ['test']}), \
             patch('engine.image_post_markdown', return_value=('图文标题', '图文正文')), \
             patch('engine.audio_transcription', side_effect=AssertionError):
            reply = process.process({'url': 'https://www.xiaohongshu.com/explore/abc123'})
        self.assertEqual(reply, {'status': 'ready', 'title': '图文标题', 'markdown': '图文正文'})


if __name__ == '__main__':
    unittest.main()
