"""Strict platform URLs and redirect checks for the stateless desktop worker."""
import re
from urllib.parse import parse_qsl, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

# Deliberately allow specific public entry points, never a plain webpage, an
# arbitrary service sharing a registrable domain, or a URL with user info.
HOSTS = {
    '抖音': {'douyin.com', 'www.douyin.com', 'v.douyin.com', 'jingxuan.douyin.com',
           'www.iesdouyin.com', 'iesdouyin.com', 'm.douyin.com'},
    'B 站': {'b23.tv', 'www.bilibili.com', 'bilibili.com', 'm.bilibili.com'},
    '小红书': {'xiaohongshu.com', 'www.xiaohongshu.com', 'xhslink.com', 'xhslink.cn'},
    '公众号': {'mp.weixin.qq.com'},
}
SHORT = {'v.douyin.com', 'b23.tv', 'xhslink.com', 'xhslink.cn'}
PATHS = {
    '抖音': r'/(?:share/|m/)?(?:video|note)/[0-9]+/?',
    'B 站': r'/video/(?:BV[a-zA-Z0-9]+|av[0-9]+)/?',
    '小红书': r'/(?:explore|discovery/item)/[0-9a-fA-F]+/?',
    '公众号': r'/s(?:/[A-Za-z0-9_-]+)?/?',
}
MEDIA_SUFFIXES = ('bilivideo.com', 'bilivideo.cn', 'hdslb.com', 'bilivideo.net',
                  'bilibili.com', 'douyinvod.com', 'douyin.com', 'bytecdn.cn',
                  'xhscdn.com', 'xiaohongshu.com', 'douyinpic.com',
                  'edge.mountaintoys.cn', 'mmbiz.qpic.cn', 'mmbiz.qlogo.cn',
                  'mp.weixin.qq.com')
BILIBILI_MEDIA_SUFFIXES = ('bilivideo.com', 'bilivideo.cn', 'bilivideo.net',
                           'edge.mountaintoys.cn')
BILIBILI_MEDIA_PORTS = {443, 8082}


def _parts(url):
    if not isinstance(url, str) or len(url) > 8192 or re.search(r'[\s\x00-\x1f\x7f\\<>"]', url):
        raise ValueError('网址格式不正确。')
    parsed = urlsplit(url)
    if parsed.scheme != 'https' or not parsed.hostname or parsed.netloc.lower() != parsed.hostname:
        raise ValueError('此网址不是可用的分享链接。')
    return parsed


def get_platform(url):
    try:
        host = _parts(url).hostname
    except ValueError:
        return None
    return next((name for name, hosts in HOSTS.items() if host in hosts), None)


def checked_share_url(url):
    # Older RedNote share text still uses an HTTP short link. Upgrade it
    # before making any request, just as the phone does on import.
    if isinstance(url, str):
        url = re.sub(r'^http://(?=xhslink\.(?:com|cn)/|mp\.weixin\.qq\.com/)', 'https://', url, flags=re.I)
    platform = get_platform(url)
    if not platform:
        raise ValueError('请提供抖音、B 站、小红书或公众号的 HTTPS 分享链接。')
    parts = _parts(url)
    if platform == '抖音':
        for key, value in parse_qsl(parts.query, max_num_fields=256):
            if key == 'modal_id' and re.fullmatch('[0-9]+', value):
                return 'https://www.douyin.com/video/' + value
    pattern = r'/(?:[a-zA-Z0-9_-]+/)?[a-zA-Z0-9_-]+/?' if parts.hostname in SHORT else PATHS[platform]
    if not re.fullmatch(pattern, parts.path):
        raise ValueError('请提供单条视频、图文或公众号文章的分享链接。')
    if platform == '公众号' and parts.path.rstrip('/') == '/s':
        params = dict(parse_qsl(parts.query, max_num_fields=256))
        if not all(params.get(key) for key in ('__biz', 'mid', 'sn')):
            raise ValueError('请提供完整的公众号文章链接。')
    return parts._replace(fragment='').geturl()


def checked_media_url(url):
    if not isinstance(url, str) or len(url) > 8192 or re.search(r'[\s\x00-\x1f\x7f\\<>"]', url):
        raise ValueError('媒体来源不受支持。')
    if url.startswith('//'):
        url = 'https:' + url
    if url.startswith('http://'):
        url = 'https://' + url[7:]
    parsed = urlsplit(url)
    host = (parsed.hostname or '').lower()
    if parsed.scheme != 'https' or not host or parsed.username is not None or parsed.password is not None:
        raise ValueError('媒体来源不受支持。')
    try:
        port = parsed.port
    except ValueError:
        raise ValueError('媒体来源不受支持。')
    netloc = parsed.netloc.lower()
    expected = host if port is None else f'{host}:{port}'
    if netloc != expected:
        raise ValueError('媒体来源不受支持。')
    if not any(host == base or host.endswith('.' + base) for base in MEDIA_SUFFIXES):
        raise ValueError('媒体来源不受支持。')
    if port is not None:
        is_bili = any(host == base or host.endswith('.' + base) for base in BILIBILI_MEDIA_SUFFIXES)
        if not is_bili or port not in BILIBILI_MEDIA_PORTS:
            raise ValueError('媒体来源不受支持。')
    return url


def bilibili_player_url(url):
    """Translate a verified mobile landing page to the extractor's desktop URL.

    The short-link redirect includes share-session and device identifiers. The
    video ID and optional anthology part are sufficient to play the chosen item.
    """
    parts = urlsplit(checked_share_url(url))
    if parts.hostname not in HOSTS['B 站'] - SHORT:
        raise ValueError('B 站链接未指向单条视频。')
    page = dict(parse_qsl(parts.query, max_num_fields=256)).get('p')
    if page is not None and not re.fullmatch(r'[1-9][0-9]{0,5}', page):
        raise ValueError('B 站分集编号不正确。')
    return parts._replace(netloc='www.bilibili.com', query='p=' + page if page else '').geturl()


class ShareRedirects(HTTPRedirectHandler):
    def redirect_request(self, request, response, code, message, headers, new_url):
        platform = get_platform(request.full_url)
        # Some Bilibili and RedNote short URLs point to HTTP landing pages.
        # Only accept the HTTPS equivalent, and still validate host and path.
        if platform in ('B 站', '小红书', '公众号'):
            new_url = re.sub(r'^http://', 'https://', new_url, flags=re.I)
        if platform == '公众号' and any(
                token in new_url.lower() for token in ('wappoc_appmsgcaptcha', 'secitptpage/verify')):
            raise ValueError('公众号文章触发了微信验证，请稍后再试或手动复制正文。')
        if not platform or get_platform(new_url) != platform:
            raise ValueError('分享链接跳转到其他网站。')
        return super().redirect_request(request, response, code, message, headers,
                                        checked_share_url(new_url))


class MediaRedirects(HTTPRedirectHandler):
    def redirect_request(self, request, response, code, message, headers, new_url):
        return super().redirect_request(request, response, code, message, headers,
                                        checked_media_url(new_url))


def resolve_share(url, user_agent):
    url = checked_share_url(url)
    if urlsplit(url).hostname not in SHORT:
        return url
    opener = build_opener(ShareRedirects())
    with opener.open(Request(url, headers={'User-Agent': user_agent}), timeout=12) as response:
        resolved = checked_share_url(response.geturl())
    if get_platform(resolved) != get_platform(url) or urlsplit(resolved).hostname in SHORT:
        raise ValueError('短链接未指向可用的作品。')
    return resolved


def get_bytes(url, headers=None, limit=2_000_000):
    request = Request(checked_media_url(url), headers=headers or {})
    with build_opener(MediaRedirects()).open(request, timeout=18) as response:
        data = response.read(limit + 1)
    if len(data) > limit:
        raise ValueError('字幕大小超出限制。')
    return data
