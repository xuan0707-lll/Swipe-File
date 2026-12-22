"""Tests for WeChat Official Account (公众号) URL checks and HTML extraction."""
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import engine
import process
import sources
import wechat


SAMPLE_HTML = """<!DOCTYPE html>
<html>
<head>
  <meta property="og:title" content="如何用三个问题聊透选题">
  <meta property="og:description" content="一段摘要">
  <meta property="og:image" content="https://mmbiz.qpic.cn/mmbiz_jpg/abc/0?wx_fmt=jpeg">
  <meta name="author" content="测试公众号">
  <script>
    var msg_title = '如何用三个问题聊透选题';
    var nickname = '测试公众号';
    var msg_cdn_url = 'https://mmbiz.qpic.cn/mmbiz_jpg/abc/0?wx_fmt=jpeg';
  </script>
</head>
<body>
  <h1 id="activity-name">如何用三个问题聊透选题</h1>
  <a id="js_name">测试公众号</a>
  <div id="js_content">
    <section>
      <p>第一段正文，包含<strong>加粗重点</strong>与&amp;转义与\u200b零宽字符。</p>
      <img data-src="https://mmbiz.qpic.cn/mmbiz_jpg/inline1/0?wx_fmt=jpeg" />
      <div style="display:none">隐藏噪声文字</div>
      <h2>小标题</h2>
      <p>第二段内容<br/>换行继续。</p>
      <img data-src="https://mmbiz.qpic.cn/mmbiz_jpg/broken/0?wx_fmt=jpeg" />
      <img data-src="https://evil.example/tracker.png" />
      <ul><li>要点一</li><li>要点二</li></ul>
      <blockquote>一段引用</blockquote>
      <script>window.evil = 1;</script>
    </section>
  </div>
</body>
</html>
"""


class WeChatTests(unittest.TestCase):
    def test_url_validation_and_upgrade(self):
        self.assertEqual(
            sources.checked_share_url('http://mp.weixin.qq.com/s/Abc_123-def'),
            'https://mp.weixin.qq.com/s/Abc_123-def',
        )
        legacy = 'https://mp.weixin.qq.com/s?__biz=MzA=&mid=123&idx=1&sn=abc#rd'
        self.assertEqual(
            sources.checked_share_url(legacy),
            'https://mp.weixin.qq.com/s?__biz=MzA=&mid=123&idx=1&sn=abc',
        )
        self.assertEqual(sources.get_platform(legacy), '公众号')
        for bad in (
            'https://mp.weixin.qq.com/s',
            'https://mp.weixin.qq.com/s?__biz=MzA=',
            'https://mp.weixin.qq.com/mp/profile_ext?action=home',
            'https://mp.weixin.qq.com.evil.test/s/Abc123',
            'https://evil.qq.com/s/Abc123',
        ):
            with self.subTest(url=bad), self.assertRaises(ValueError):
                sources.checked_share_url(bad)

    def test_media_url_accepts_mmbiz_domains(self):
        self.assertEqual(
            sources.checked_media_url('http://mmbiz.qpic.cn/mmbiz_jpg/abc/0'),
            'https://mmbiz.qpic.cn/mmbiz_jpg/abc/0',
        )
        self.assertEqual(
            sources.checked_media_url('https://mmbiz.qlogo.cn/mmbiz_png/def/0'),
            'https://mmbiz.qlogo.cn/mmbiz_png/def/0',
        )

    def test_parse_article_html_to_clean_markdown_blocks(self):
        url = 'https://mp.weixin.qq.com/s/Abc_123-def'
        info = wechat.parse_wechat_html(url, SAMPLE_HTML, user_agent='UA')
        self.assertEqual(info['id'], 'wx_Abc_123-def')
        self.assertEqual(info['webpage_url'], url)
        self.assertEqual(info['title'], '如何用三个问题聊透选题')
        self.assertEqual(info['uploader'], '测试公众号')
        self.assertEqual(info['thumbnail'], 'https://mmbiz.qpic.cn/mmbiz_jpg/abc/0?wx_fmt=jpeg')
        blocks = info['article_paragraphs']
        self.assertIn('第一段正文，包含**加粗重点**与&转义与零宽字符。', blocks)
        self.assertIn('### 小标题', blocks)
        self.assertIn('第二段内容\n换行继续。', blocks)
        self.assertIn('- 要点一', blocks)
        self.assertIn('- 要点二', blocks)
        self.assertIn('> 一段引用', blocks)
        self.assertEqual(info['article_image_urls'], [
            'https://mmbiz.qpic.cn/mmbiz_jpg/inline1/0?wx_fmt=jpeg',
            'https://mmbiz.qpic.cn/mmbiz_jpg/broken/0?wx_fmt=jpeg',
        ])
        joined = '\n'.join(blocks)
        self.assertNotIn('隐藏噪声文字', joined)
        self.assertNotIn('window.evil', joined)

    def test_download_article_images_preserves_order_and_skips_broken(self):
        url = 'https://mp.weixin.qq.com/s/Abc_123-def'
        info = wechat.parse_wechat_html(url, SAMPLE_HTML, user_agent='UA')
        def fake_get(img_url, headers=None, limit=0):
            if 'broken' in img_url:
                raise ValueError('下载失败')
            return b'raw-image'
        with patch('wechat.get_bytes', side_effect=fake_get), \
                patch('material.jpeg', return_value=b'\xff\xd8ok'):
            blocks, images = wechat.download_article_images(info)
        self.assertEqual(len(images), 1)
        name = next(iter(images))
        first_idx = blocks.index('第一段正文，包含**加粗重点**与&转义与零宽字符。')
        img_idx = blocks.index(f'![配图](../附件/{name})')
        heading_idx = blocks.index('### 小标题')
        self.assertLess(first_idx, img_idx)
        self.assertLess(img_idx, heading_idx)

    def test_verify_wall_and_deleted_errors(self):
        url = 'https://mp.weixin.qq.com/s/Abc123'
        with self.assertRaisesRegex(ValueError, '微信验证'):
            wechat.parse_wechat_html(url, '<html><body>当前环境异常，完成验证后即可继续访问</body></html>')
        with self.assertRaisesRegex(ValueError, '已被删除'):
            wechat.parse_wechat_html(url, '<html><body>该内容已被发布者删除</body></html>')

    def test_process_skips_whisper_and_writes_article_section(self):
        url = 'https://mp.weixin.qq.com/s/Abc_123-def'
        info = wechat.parse_wechat_html(url, SAMPLE_HTML, user_agent='UA')
        with patch('process.resolve_share', return_value=url), \
                patch('engine.extract_metadata', return_value=info), \
                patch('engine.audio_transcription', side_effect=AssertionError('must not call whisper')), \
                patch('wechat.get_bytes', return_value=b'raw-image'), \
                patch('material.jpeg', return_value=b'\xff\xd8ok'), \
                patch('material.cover', return_value={}):
            result = process.process({'url': url, 'note': '参考结构'})
        self.assertEqual(result['status'], 'ready')
        self.assertEqual(result['title'], '如何用三个问题聊透选题')
        md = result['markdown']
        self.assertIn('平台: "公众号"', md)
        self.assertIn('内容类型: "文章"', md)
        self.assertIn('## 文章正文', md)
        self.assertIn('第一段正文，包含**加粗重点**与&转义与零宽字符。', md)
        self.assertIn('![配图](../附件/', md)
        self.assertEqual(len(result['images']), 1)
        self.assertIn('## 我的备注\n\n参考结构', md)

    def test_extract_metadata_does_not_fallback_to_ytdlp(self):
        url = 'https://mp.weixin.qq.com/s/Abc_123-def'
        with patch('wechat.public_wechat_article', side_effect=ValueError('公众号文章触发了微信验证，请稍后再试或手动复制正文。')), \
                patch('engine.subprocess.run', side_effect=AssertionError('must not call yt-dlp')):
            with self.assertRaisesRegex(ValueError, '微信验证'):
                engine.extract_metadata(url)


if __name__ == '__main__':
    unittest.main()
