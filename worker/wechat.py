"""Public WeChat Official Account (公众号) article reader using only stdlib."""
from hashlib import sha256
import html
from html.parser import HTMLParser
import re
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit
from urllib.request import Request, build_opener

from sources import ShareRedirects, checked_share_url

MAX_HTML_BYTES = 5_000_000

_VERIFY_MARKERS = (
    'secitptpage/verify',
    'wappoc_appmsgcaptcha',
    '当前环境异常，完成验证后即可继续访问',
    '环境异常',
    '去验证',
)
_DELETED_MARKERS = (
    '该内容已被发布者删除',
    '此内容因违规无法查看',
    '此内容发送失败无法查看',
    '该公众号已迁移',
    '该内容暂无法查看',
    '内容已被删除',
)
_SKIP_TAGS = {'script', 'style', 'svg', 'noscript', 'iframe', 'template', 'mp-common-profile'}
_BLOCK_TAGS = {'p', 'div', 'section', 'article', 'blockquote', 'pre', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'li', 'tr'}
_ZERO_WIDTH = re.compile(r'[\u200b\u200c\u200d\ufeff]')


def _clean(value):
    if not isinstance(value, str):
        return ''
    text = html.unescape(_ZERO_WIDTH.sub('', value))
    return re.sub(r'[ \t\r\f\v]+', ' ', text).strip()


def _js_unescape(value):
    if not value:
        return ''
    # Decode common JS hex/unicode escapes used in inline msg_title / nickname / msg_cdn_url.
    def replace(match):
        token = match.group(0)
        if token.startswith(r'\x') and len(token) == 4:
            return chr(int(token[2:], 16))
        if token.startswith(r'\u') and len(token) == 6:
            return chr(int(token[2:], 16))
        return {r'\n': '\n', r'\r': '\r', r'\t': '\t', r'\/': '/', r'\"': '"', r"\'": "'", r'\\': '\\'}.get(token, token)
    return re.sub(r'\\(?:x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|[nrt/\\"\'])', replace, value)


def _meta(document, key):
    for pattern in (
        rf'<meta[^>]+(?:property|name)\s*=\s*["\']{re.escape(key)}["\'][^>]+content\s*=\s*["\']([^"\']*)["\']',
        rf'<meta[^>]+content\s*=\s*["\']([^"\']*)["\'][^>]+(?:property|name)\s*=\s*["\']{re.escape(key)}["\']',
    ):
        match = re.search(pattern, document, re.I)
        if match:
            value = _clean(match.group(1))
            if value:
                return value
    return ''


def _js_var(document, name):
    patterns = (
        rf'(?:var|let|const)\s+{re.escape(name)}\s*=\s*htmlDecode\(\s*["\']((?:\\.|[^"\'])*)["\']\s*\)',
        rf'(?:var|let|const)\s+{re.escape(name)}\s*=\s*["\']((?:\\.|[^"\'])*)["\']',
        rf'{re.escape(name)}\s*:\s*JsDecode\(\s*["\']((?:\\.|[^"\'])*)["\']\s*\)',
        rf'{re.escape(name)}\s*:\s*["\']((?:\\.|[^"\'])*)["\']',
    )
    for pattern in patterns:
        match = re.search(pattern, document)
        if match:
            value = _clean(_js_unescape(match.group(1)))
            if value:
                return value
    return ''


def _tag_text(document, tag, element_id):
    match = re.search(
        rf'<{tag}[^>]+id\s*=\s*["\']{re.escape(element_id)}["\'][^>]*>(.*?)</{tag}>',
        document,
        re.I | re.S,
    )
    if not match:
        return ''
    return _clean(re.sub(r'<[^>]+>', '', match.group(1)))


def _extract_js_content(document):
    opener = re.search(r'<div[^>]+id\s*=\s*["\']js_content["\'][^>]*>', document, re.I)
    if not opener:
        return ''
    pos = opener.end()
    depth = 1
    for match in re.finditer(r'<(/?)div\b[^>]*>', document[pos:], re.I):
        if match.group(1) == '/':
            depth -= 1
            if depth == 0:
                return document[pos:pos + match.start()]
        elif not match.group(0).rstrip().endswith('/>'):
            depth += 1
    return document[pos:]


class _ArticleParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.blocks = []
        self._buf = []
        self._skip_depth = 0
        self._heading = None
        self._blockquote_depth = 0
        self._list_depth = 0
        self._in_li = False
        self._in_pre = False
        self._style_stack = []

    def _hidden(self, attrs):
        for key, value in attrs:
            if key == 'style' and value:
                compact = re.sub(r'\s+', '', value.lower())
                if 'display:none' in compact or 'visibility:hidden' in compact:
                    return True
        return False

    def _flush(self):
        if not self._buf:
            return
        raw = ''.join(self._buf)
        self._buf.clear()
        raw = _ZERO_WIDTH.sub('', raw)
        if self._in_pre:
            text = raw.strip('\n')
            if text.strip():
                self.blocks.append(f'```\n{text}\n```')
            return
        lines = [re.sub(r'[ \t\r\f\v]+', ' ', line).strip() for line in raw.split('\n')]
        text = '\n'.join(line for line in lines if line).strip()
        if not text:
            return
        if self._heading:
            self.blocks.append(f'### {text}')
        elif self._in_li:
            indent = '  ' * max(0, self._list_depth - 1)
            self.blocks.append(f'{indent}- {text}')
        elif self._blockquote_depth > 0:
            self.blocks.append('\n'.join(f'> {line}' for line in text.split('\n')))
        else:
            self.blocks.append(text)

    def handle_starttag(self, tag, attrs):
        tag = tag.lower()
        hidden = self._hidden(attrs)
        self._style_stack.append(hidden)
        if self._skip_depth > 0 or tag in _SKIP_TAGS or hidden:
            if tag not in {'br', 'hr', 'img', 'meta', 'input', 'link'}:
                self._skip_depth += 1
            return
        if tag == 'br':
            self._buf.append('\n')
            return
        if tag in {'ul', 'ol'}:
            self._flush()
            self._list_depth += 1
            return
        if tag in _BLOCK_TAGS:
            self._flush()
            if tag in {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'}:
                self._heading = tag
            elif tag == 'blockquote':
                self._blockquote_depth += 1
            elif tag == 'li':
                self._in_li = True
            elif tag == 'pre':
                self._in_pre = True

    def handle_endtag(self, tag):
        tag = tag.lower()
        if self._skip_depth > 0:
            if tag not in {'br', 'hr', 'img', 'meta', 'input', 'link'}:
                self._skip_depth -= 1
            if self._style_stack:
                self._style_stack.pop()
            return
        if self._style_stack:
            self._style_stack.pop()
        if tag in {'ul', 'ol'}:
            self._flush()
            self._list_depth = max(0, self._list_depth - 1)
            return
        if tag in _BLOCK_TAGS:
            self._flush()
            if tag == self._heading:
                self._heading = None
            elif tag == 'blockquote':
                self._blockquote_depth = max(0, self._blockquote_depth - 1)
            elif tag == 'li':
                self._in_li = False
            elif tag == 'pre':
                self._in_pre = False

    def handle_data(self, data):
        if self._skip_depth == 0:
            self._buf.append(data)

    def finish(self):
        self._flush()
        # Deduplicate immediate identical empty/divider noise while keeping genuine repeats.
        cleaned = []
        for block in self.blocks:
            if block and (not cleaned or block != cleaned[-1] or len(block) > 4):
                cleaned.append(block)
        return cleaned


def canonical_article_url(url):
    parts = urlsplit(checked_share_url(url))
    path = parts.path.rstrip('/')
    if re.fullmatch(r'/s/[A-Za-z0-9_-]+', path):
        return f'https://mp.weixin.qq.com{path}'
    query = dict(parse_qsl(parts.query, max_num_fields=256))
    kept = [(key, query[key]) for key in ('__biz', 'mid', 'idx', 'sn') if query.get(key)]
    return urlunsplit(('https', 'mp.weixin.qq.com', '/s', urlencode(kept), ''))


def article_id(url):
    parts = urlsplit(url)
    match = re.fullmatch(r'/s/([A-Za-z0-9_-]+)/?', parts.path)
    if match:
        return 'wx_' + match.group(1)[:44]
    return 'wx_' + sha256(canonical_article_url(url).encode('utf-8')).hexdigest()[:16]


def parse_wechat_html(url, document, user_agent=''):
    lower = document.lower()
    content_html = _extract_js_content(document)
    if not content_html:
        if any(marker.lower() in lower for marker in _VERIFY_MARKERS):
            raise ValueError('公众号文章触发了微信验证，请稍后再试或手动复制正文。')
        if any(marker in document for marker in _DELETED_MARKERS):
            raise ValueError('这篇公众号文章已被删除或无法公开访问。')

    title = (_js_var(document, 'msg_title')
             or _meta(document, 'og:title')
             or _tag_text(document, 'h1', 'activity-name')
             or _tag_text(document, 'h2', 'activity-name'))
    author = (_js_var(document, 'nickname')
              or _tag_text(document, 'a', 'js_name')
              or _tag_text(document, 'span', 'js_name')
              or _meta(document, 'author')
              or _js_var(document, 'user_name'))
    description = (_meta(document, 'og:description')
                   or _js_var(document, 'msg_desc')
                   or _meta(document, 'description'))
    thumbnail = (_js_var(document, 'msg_cdn_url')
                 or _meta(document, 'og:image')
                 or _js_var(document, 'cdn_url'))

    parser = _ArticleParser()
    if content_html:
        parser.feed(content_html)
        parser.close()
    blocks = parser.finish()
    if not blocks and description:
        blocks = [description]
    if not blocks:
        if any(marker.lower() in lower for marker in _VERIFY_MARKERS):
            raise ValueError('公众号文章触发了微信验证，请稍后再试或手动复制正文。')
        raise ValueError('这篇公众号文章没有可读取的正文内容。')

    canonical = canonical_article_url(url)
    return {
        'id': article_id(canonical),
        'webpage_url': canonical,
        'title': title,
        'original_title': title,
        'description': description if description and description != blocks[0] else '',
        'thumbnail': thumbnail,
        'uploader': author,
        'article_paragraphs': blocks,
        'http_headers': {'User-Agent': user_agent, 'Referer': 'https://mp.weixin.qq.com/'},
    }


def public_wechat_article(url, user_agent):
    url = checked_share_url(url)
    opener = build_opener(ShareRedirects())
    headers = {
        'User-Agent': user_agent,
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9',
    }
    with opener.open(Request(url, headers=headers), timeout=15) as response:
        final_url = response.geturl()
        if any(token in final_url.lower() for token in ('wappoc_appmsgcaptcha', 'secitptpage/verify')):
            raise ValueError('公众号文章触发了微信验证，请稍后再试或手动复制正文。')
        raw = response.read(MAX_HTML_BYTES + 1)
    if len(raw) > MAX_HTML_BYTES:
        raise ValueError('公众号文章体积超出限制。')
    document = raw.decode('utf-8', errors='replace')
    info = parse_wechat_html(final_url, document, user_agent=user_agent)
    return info
