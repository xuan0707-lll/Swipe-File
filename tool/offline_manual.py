"""Build a self-contained user manual with the same screenshots as GitHub.

Install Markdown and lxml, then run python3 tool/offline_manual.py OUTPUT.html.
The input paths resolve relative to this repository, not the current directory.
"""
import argparse
import base64
import re
from copy import deepcopy
from html import escape
from pathlib import Path
from urllib.parse import quote, unquote, urlsplit

import markdown
from lxml import html

ROOT = Path(__file__).resolve().parents[1]
PAGES = {
    'docs/使用说明.md': 'guide',
    'INSTALL.md': 'install',
    'browser/README.md': 'browser',
    'CHANGELOG.md': 'changes',
    'README.md': 'home',
}
LABELS = {
    'guide': '使用教程', 'install': '安装与配对', 'browser': '扩展速查',
    'changes': '更新说明', 'home': '项目介绍',
}
REPO = 'https://github.com/xuan0707-lll/inspiration-next'
ICON = 'app/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_128.png'
# On narrow screens show the two halves of a comparison vertically. Keep the
# full original in the document so that the expanded view also works offline.
PAIRS = {
    'mac-collect', 'mac-settings', 'extension-import', 'mobile-article',
    'mobile-reader', 'mobile-connect', 'phone-organize', 'android-setup',
    'android-offline', 'android-capture', 'iphone-shortcut', 'account',
}
STYLE = """

:root{--ink:#1a222e;--sub:#596575;--line:#e4e8ed;--blue:#045fc4;--hi:#ecf4ff;--base:#fff;--head:#fff;--muted:#f6f8fb}
*{box-sizing:border-box}
body{margin:0;background:var(--base);color:var(--ink);font:16.5px/1.8 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",system-ui,sans-serif;-webkit-font-smoothing:antialiased}
a{color:var(--blue);text-decoration:none;text-underline-offset:.2em}
a:hover{text-decoration:underline}
#menu,.close{display:none}
header{position:sticky;top:0;z-index:5;background:var(--head);border-bottom:1px solid var(--line)}
header>div,.wrap{max-width:1170px;margin:auto;display:flex;padding:0 32px;align-items:center}
header>div{height:65px;gap:15px}
header a{color:var(--ink);font-weight:600;display:flex;align-items:center;gap:7px;font-size:19px}
header a:hover,nav a:hover{text-decoration:none}
header img{height:39px;width:39px;object-fit:contain}
header span{color:var(--sub);font-size:14px;border-left:1px solid var(--line);padding-left:15px;line-height:1.25}
header small{margin-left:auto;color:var(--sub);font-size:13px;letter-spacing:.02em}
.wrap{align-items:flex-start;gap:28px}
nav{position:sticky;top:65px;width:236px;flex-shrink:0;max-height:calc(100vh - 66px);padding:32px 16px 48px 0;overflow:auto;scrollbar-width:thin}
nav a,nav b{display:block;line-height:1.45;color:#455368;border-radius:7px;font-size:14px;padding:7px 12px;margin:2px 0}
nav a:hover{background:var(--muted)}
nav a:focus{background:var(--hi);color:var(--blue);font-weight:600}
nav b{font-size:12px;font-weight:560;color:#687487;padding:0 12px 6px;letter-spacing:.06em}
nav b:not(:first-child){margin:21px 0 1px;border-top:1px solid var(--line);padding-top:20px}
main{min-width:0;flex:1;padding:0 4px 90px 0;overflow-wrap:anywhere}
h1,h2,h3{line-height:1.35;text-wrap:balance;scroll-margin-top:88px}
h1{font-size:36px;font-weight:700;letter-spacing:-.035em;margin:36px 0 18px}
h2{font-size:26px;margin:52px 0 19px;border-top:1px solid var(--line);padding-top:30px;letter-spacing:-.015em}
h3{font-size:20px;margin:34px 0 12px}
h2+h3{margin-top:20px}
section>h2:first-of-type{margin-top:25px;padding-top:8px;border:0}
section[data-section="guide"]>h1+p{color:var(--sub);font-size:16px}
section+section{margin-top:70px;border-top:3px solid var(--line);padding-top:8px}
p,ol{margin:13px 0 17px}
strong{font-weight:640}
strong.shortcut{white-space:nowrap}
ol,ul{padding-left:1.5em}li{margin:9px 0}li::marker{color:var(--blue);font-weight:600}
.plate{margin:22px auto 26px;text-align:center;line-height:0;scroll-margin-top:82px}
.plate .expand{display:inline-block;max-width:100%;cursor:zoom-in}
.plate img{max-width:100%;height:auto;display:block;border-radius:13px}
code{font: .89em/1.6 ui-monospace,SFMono-Regular,Consolas,monospace;background:var(--muted);padding:2px 5px;border-radius:4px}
pre{white-space:pre-wrap;overflow-wrap:anywhere;background:var(--muted);border-radius:10px;padding:12px 18px}
pre code{padding:0}
details{margin:15px 0 20px;padding:11px 17px;background:var(--muted);border:1px solid var(--line);border-radius:10px}
summary{cursor:pointer;font-weight:550;color:var(--blue);font-size:15px}
hr{border:0;border-top:1px solid var(--line);margin:36px 0 20px}
hr+p{font-size:14px;color:var(--sub)}
@media(max-width:940px){.wrap{gap:25px}nav{width:223px}header>div,.wrap{padding:0 26px}}
@media(max-width:748px){
body{font-size:16px;line-height:1.76}header>div,.wrap{padding:0 19px}header>div{height:55px;gap:9px}
header a{font-size:17px;gap:4px}header img{width:32px;height:32px}header span{padding-left:9px;font-size:13px}header small{display:none}
#menu{display:block;color:var(--blue);margin-left:auto;font-size:15px;padding:6px 1px 6px 13px}
.wrap{display:block}main{padding-right:0}
nav{display:none;position:fixed;top:55px;left:0;right:0;width:100%;max-height:calc(100dvh - 55px);background:white;z-index:4;padding:17px 18px 35px;border-bottom:1px solid var(--line);box-shadow:0 12px 25px #1f38431a}
nav:target .close{display:block;float:right;padding:0 12px;color:var(--blue)}
nav:target{display:block}nav a{font-size:15px;padding:7px 10px}
h1{font-size:28px;margin:24px 0 13px}h2{font-size:23px;margin:35px 0 14px;padding-top:25px}h3{font-size:18px;margin-top:26px}
h1,h2,h3{scroll-margin-top:73px}p{margin:12px 0 15px}.plate{margin:18px -8px 23px}.plate img{border-radius:8px}section+section{margin-top:40px}
}
.pair span:last-child{display:none}
.pair span:first-child{display:block}
@media(max-width:620px){
.plate .pair{display:block}.pair span,.pair span:last-child{display:block;overflow:hidden;border-radius:12px}
.pair span+span{margin-top:10px}.plate .pair img{max-width:none;width:200%}
.pair span:last-child img{transform:translateX(-50%)}.plate .pair img{border-radius:0}
}
@media print{.close,header,nav{display:none!important}.wrap{display:block;padding:0}body{font-size:11pt}.plate img{max-height:46vh;width:auto}h1,h2,h3{break-after:avoid}section+section{break-before:page}}
blockquote{margin:18px 0;padding:1px 18px;border-left:4px solid #2278da;background:#edf5ff;border-radius:8px}
table{border-collapse:collapse;width:100%;font-size:15px}
td,th{padding:10px 12px;border:1px solid #dde5ee;vertical-align:top;text-align:left}
th{background:var(--muted)}
@media(max-width:620px){
  .plate .offset span:last-child img{transform:translateX(-49%)}
}
@media screen{
  .plate .expand:target{position:fixed;inset:0;z-index:10;display:flex;
    overflow:auto;background:rgba(17,24,36,.88);padding:14px;overscroll-behavior:contain;cursor:auto}
  .plate .expand:target span:first-child{overflow:visible;flex:none;margin:auto}
  .plate .expand:target span+span{display:none}
  .plate .expand:target img{width:auto;max-width:min(200vw,1500px);margin:auto;flex:none}
  .plate .expand:target + .close{display:block;position:fixed;top:14px;right:16px;z-index:11;
    background:#1c232e;color:white;border-radius:24px;font-size:14px;line-height:1.8;padding:5px 14px}
}
"""


def png(path):
    data = path.read_bytes()
    if not data.startswith(b'\x89PNG\r\n\x1a\n'):
        raise ValueError(f'Invalid PNG: {path.name}')
    return 'data:image/png;base64,' + base64.b64encode(data).decode('ascii')


def version_label():
    manifest = (ROOT / 'app/pubspec.yaml').read_text(encoding='utf-8')
    version = re.search(r'^version: (\d+\.\d+\.\d+)\+(\d+)\s*$', manifest, re.MULTILINE)
    if not version:
        raise ValueError('Missing version or build number in app/pubspec.yaml')
    return version.groups()


def check_version(prefix, text, version, build):
    if prefix == 'guide':
        # Ignore incidental references to older builds later in the guide.
        line = text.split('\n## ', 1)[0]
    elif prefix == 'changes':
        line = next((s for s in text.splitlines() if s.startswith('## ')), '')
    else:
        return
    current = r'(?<![\d.])' + re.escape(version) + rf'(?![\d.])[^\n]*构建\s*{build}(?!\d)'
    if not re.search(current, line):
        raise ValueError(f'{prefix} needs a version review for {version} · 构建 {build}')


def local_path(source, url):
    path = (source.parent / unquote(url.path)).resolve() if url.path else source
    relative = path.relative_to(ROOT).as_posix()
    if not path.is_file():
        raise FileNotFoundError(relative)
    return path


def embed_images(page, source, prefix):
    for img in page.xpath('.//img'):
        url = urlsplit(img.get('src', ''))
        if url.scheme or url.netloc or url.query or not img.get('alt', '').strip():
            raise ValueError(f'Invalid screenshot in {source.name}')
        path = local_path(source, url)
        path.relative_to(ROOT / 'docs/images')
        img.set('src', png(path))
        link = img.getparent()
        if link.tag != 'a':
            continue
        target = urlsplit(link.get('href', ''))
        if target.scheme or target.netloc or target.query or local_path(source, target) != path:
            raise ValueError(f'Screenshot link mismatch: {path.name}')

        # Native fragment navigation also works in HTML viewers with scripts
        # disabled. The return anchor is outside the fixed-position image.
        wrapper = link.getparent()
        key = f'{prefix}-{path.stem}'
        if len(wrapper.xpath('./a')) > 1:
            box = html.Element('span', {'class': 'plate', 'id': 'figure-' + key})
            link.addprevious(box)
            box.append(link)
            wrapper = box
        else:
            wrapper.set('class', 'plate')
            wrapper.set('id', 'figure-' + key)
        link.set('id', 'zoom-' + key)
        link.set('class', 'expand')
        link.set('href', '#zoom-' + key)
        wrapper.append(html.fragment_fromstring(
            f'<a class="close" href="#figure-{escape(key)}">关闭大图</a>'))
        if path.stem in PAIRS:
            link.classes.add('pair')
            if path.stem in ('mac-collect', 'mac-settings'):
                link.classes.add('offset')
            for image in (img, deepcopy(img)):
                span = html.Element('span')
                span.append(image)
                link.append(span)
                if image is not img:
                    span.set('aria-hidden', 'true')


def resolve_links(page, source):
    for link in page.xpath('.//a[@href]'):
        url = urlsplit(link.get('href'))
        if url.scheme == 'https' and url.netloc:
            continue
        if url.scheme or url.netloc or url.query:
            raise ValueError(f'Unexpected link in {source.name}')
        rel = local_path(source, url).relative_to(ROOT).as_posix()
        suffix = unquote(url.fragment)
        if rel in PAGES:
            target = PAGES[rel] + ('-' + suffix if suffix else '')
            link.set('href', '#' + target)
        elif not link.xpath('./img'):
            link.set('href', f'{REPO}/blob/main/{quote(rel)}' + ('#' + suffix if suffix else ''))


def nav_link(key, title):
    return f'<a href="#{escape(key)}">{escape(title)}</a>'


def render():
    version, build = version_label()
    label = f'{version} · 构建 {build}'
    sections, nav = [], ['<b>操作指南</b>']
    for filename, prefix in PAGES.items():
        source = ROOT / filename
        text = source.read_text(encoding='utf-8')
        check_version(prefix, text, version, build)
        # GitHub expands Markdown inside details; Python-Markdown needs opt-in.
        content = markdown.markdown(
            text.replace('<details>', '<details markdown="1">'),
            extensions=['tables', 'fenced_code', 'sane_lists', 'md_in_html'])
        page = html.fragment_fromstring(content, create_parent='section')
        page.set('data-section', prefix)
        for keys in page.xpath('.//strong'):
            if keys.text_content().startswith(('Ctrl + ', 'Control + ')):
                keys.classes.add('shortcut')
        if prefix == 'install':
            nav.append('<b>其他说明</b>')
        nav.append(nav_link(prefix, LABELS[prefix]))
        for heading in page.xpath('.//h1|.//h2|.//h3|.//h4'):
            title = heading.text_content()
            slug = re.sub(r'[^\w -]', '', title.strip().lower()).replace(' ', '-')
            key = prefix if heading.tag == 'h1' else f'{prefix}-{slug}'
            heading.set('id', key)
            if prefix == 'guide' and heading.tag == 'h2':
                nav.append(nav_link(key, title))
        resolve_links(page, source)
        embed_images(page, source, prefix)
        sections.append(html.tostring(page, encoding='unicode', method='html'))

    result = f"""<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'">
<title>灵感库图文使用手册 · {label}</title><style>{STYLE}</style></head>
<body id="top"><header><div><a href="#guide"><img alt="灵感库图标" src="{png(ROOT / ICON)}">灵感库</a>
<span>使用手册</span><small>Swipe File　/　{label}</small><a href="#nav" id="menu">目录</a></div></header>
<div class="wrap"><nav id="nav" aria-label="使用手册目录"><a class="close" href="#top">收起</a>
{''.join(nav)}</nav><main><article>{''.join(sections)}</article></main></div></body></html>"""
    doc = html.fromstring(result)
    ids = doc.xpath('//@id')
    targets = set(ids)
    if len(ids) != len(targets):
        raise ValueError('Duplicate heading or screenshot anchor')
    for link in doc.xpath('//a[starts-with(@href,"#")]/@href'):
        if unquote(link[1:]) not in targets:
            raise ValueError(f'Missing heading: {link}')
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    if args.output.suffix.lower() != '.html':
        parser.error('Use an .html output path')
    args.output.write_text(render(), encoding='utf-8')
