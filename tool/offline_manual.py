"""Render the user guide, installation notes and changelog as one offline file.

Install Markdown and lxml locally, then run python3 tool/offline_manual.py OUTPUT.
The only inputs are the checked-in documents and their PNG screenshots.
"""
import argparse
import base64
import re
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
}
REPO = 'https://github.com/xuan0707-lll/inspiration-next'
STYLE = """
*{box-sizing:border-box}
html{scroll-padding-top:22px}
body{margin:0;color:#222b37;background:#f6f8fc;font:16px/1.85 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;overflow-wrap:anywhere}
main{max-width:1130px;margin:0 auto;display:grid;grid-template-columns:225px minmax(0,1fr);gap:28px;padding:36px 22px}
nav{position:sticky;top:22px;align-self:start;max-height:calc(100vh - 44px);overflow:auto}
nav a{display:block;color:#394657;text-decoration:none;line-height:1.45;padding:6px 9px;font-size:14px;border-radius:8px}
nav a:hover,nav a:focus{background:#e4efff;color:#0759be}
nav .section{font-weight:700;font-size:16px;margin-top:14px}
nav b{font-size:13px;letter-spacing:.04em;color:#0862c8;padding:0 9px}
article{min-width:0}
section{margin-bottom:24px;background:white;border:1px solid #e1e7ef;border-radius:18px;padding:clamp(16px,4vw,44px)}
h1,h2,h3{line-height:1.4;letter-spacing:.01em;text-wrap:balance}
h1{margin-top:0;font-size:clamp(24px,4vw,32px)}
h2{border-top:1px solid #e2e8f0;margin:42px 0 20px;padding-top:24px;font-size:24px}
h3{font-size:19px;margin:28px 0 12px}
a{color:#075dc8;text-underline-offset:.2em}
blockquote{margin:18px 0;padding:1px 18px;border-left:4px solid #2278da;background:#edf5ff;border-radius:0 10px 10px 0}
img{display:block;max-width:100%;height:auto;margin:18px auto;border:1px solid #e7ebf0;border-radius:12px}
.pair{display:grid;grid-template-columns:1fr 1fr;gap:16px;align-items:start}
.pair img{margin:0 auto}
table{border-collapse:collapse;width:100%;font-size:15px}
td,th{padding:10px 12px;border:1px solid #dde5ee;vertical-align:top;text-align:left}
th,code{background:#f2f6fa}
td:first-child{width:28%}
code{border-radius:4px;padding:2px 4px}
pre{white-space:pre-wrap}
ol,ul{padding-left:1.6em}
li{margin:8px 0}
@media(max-width:810px){main{display:block;padding:12px}nav{position:static;max-height:none;margin:12px 0 24px}nav a{display:inline-block}nav b{display:block}nav .section{display:block;margin:4px 0}section{border-radius:13px}}
@media(max-width:540px){.pair{grid-template-columns:1fr}td,th{padding:8px}body{font-size:15px}}
@media print{body{background:white}nav,.back{display:none}main{display:block;padding:0}section{break-before:page;border:0;padding:0}section:first-child{break-before:auto}h1,h2,h3{break-after:avoid}img,tr{break-inside:avoid}img{max-height:82vh;object-fit:contain}}
"""


def render():
    version = re.search(r'^version: ([\d.]+)\+(\d+)', (ROOT / 'app/pubspec.yaml').read_text(
        encoding='utf-8'), re.MULTILINE)
    label = f'{version[1]} · 构建 {version[2]}'
    sections, nav, targets = [], [], set()
    current = f'{version[1]} 预览版（构建 {version[2]}）'
    for filename, prefix in PAGES.items():
        source = ROOT / filename
        text = source.read_text(encoding='utf-8')
        if prefix == 'guide' and current not in text:
            raise ValueError(f'Guide needs a version review for {label}')
        if prefix == 'changes' and f'## {version[1]} 预览版 · 构建 {version[2]} ' not in text:
            raise ValueError(f'Changelog needs a version review for {label}')
        content = markdown.markdown(text, extensions=['tables', 'fenced_code', 'sane_lists'])
        page = html.fragment_fromstring(content, create_parent='section')
        for heading in page.xpath('.//h1|.//h2|.//h3|.//h4'):
            title = heading.text_content()
            slug = re.sub(r'[^\w\s-]', '', title.lower()).replace(' ', '-')
            key = prefix if heading.tag == 'h1' else f'{prefix}-{slug}'
            if key in targets:
                raise ValueError(f'Duplicate heading: {key}')
            targets.add(key)
            heading.set('id', key)
            if heading.tag == 'h1' or (prefix == 'guide' and heading.tag == 'h2'):
                cls = 'section' if heading.tag == 'h1' else 'chapter'
                nav.append(f'<a class="{cls}" href="#{key}">{escape(title)}</a>')
        for p in page.xpath('.//p[count(img)=2]'):
            p.set('class', 'pair')
            for img in p:
                if img.tail and not img.tail.strip():
                    img.tail = None
        for img in page.xpath('.//img'):
            path = (source.parent / img.get('src')).resolve()
            path.relative_to(ROOT / 'docs/images')
            data = path.read_bytes()
            if not data.startswith(b'\x89PNG\r\n\x1a\n') or not img.get('alt'):
                raise ValueError(f'Invalid screenshot: {path.name}')
            img.set('src', 'data:image/png;base64,' + base64.b64encode(data).decode())
        for a in page.xpath('.//a[@href]'):
            url = urlsplit(a.get('href'))
            if url.scheme == 'https':
                continue
            if url.scheme or url.netloc or url.query:
                raise ValueError(f'Unexpected link in {filename}')
            path = (source.parent / unquote(url.path)).resolve() if url.path else source
            rel = path.relative_to(ROOT).as_posix()
            if not path.is_file():
                raise FileNotFoundError(rel)
            suffix = unquote(url.fragment)
            if rel in PAGES:
                target = PAGES[rel] + ('-' + suffix if suffix else '')
                a.set('href', '#' + target)
            else:
                a.set('href', f'{REPO}/blob/main/{quote(rel)}' + ('#' + suffix if suffix else ''))
        page.append(html.fragment_fromstring('<a class="back" href="#top">回到目录 ↑</a>'))
        sections.append(html.tostring(page, encoding='unicode', method='html'))
    result = f"""<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
<title>灵感库图文使用手册 · {label}</title><style>{STYLE}</style></head>
<body><main id="top"><nav aria-label="使用手册目录"><b>Swipe File · {label}</b>{''.join(nav)}</nav>
<article>{''.join(sections)}</article></main></body></html>"""
    doc = html.fromstring(result)
    for link in doc.xpath('//a[starts-with(@href,"#")]/@href'):
        if unquote(link[1:]) not in targets and link != '#top':
            raise ValueError(f'Missing heading: {link}')
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    if args.output.suffix.lower() != '.html':
        parser.error('Use an .html output path')
    args.output.write_text(render(), encoding='utf-8')
