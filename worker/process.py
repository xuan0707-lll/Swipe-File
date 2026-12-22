#!/usr/bin/env python3
"""One UTF-8 JSON document in, one out. No database or note-file writes."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

import engine
import material
from sources import checked_share_url, get_platform, resolve_share

SAMPLE = Path(__file__).resolve().parent / 'fixtures' / 'subtitles.json'


def offline_metadata(path):
    # Only test code running locally chooses the fixture; the wire request cannot.
    # Strip all URLs and media fields to guarantee the fixture never makes requests.
    with Path(path).open(encoding='utf-8') as handle:
        raw = json.load(handle)
    info = {k: raw[k] for k in ('title', 'description', 'id', 'duration', 'uploader') if k in raw}
    for key in ('subtitles', 'automatic_captions'):
        info[key] = {lang: [{'ext': t['ext'], 'data': t['data']} for t in tracks
                            if isinstance(t.get('data'), str) and t['data']]
                     for lang, tracks in raw.get(key, {}).items()}
    return info


def process(request, fixture=None, *, transcript=None, visual=False):
    if not isinstance(request, dict) or set(request) - {'url', 'note'}:
        raise ValueError('输入必须只包含 url 和可选的 note。')
    incoming, note = request.get('url'), request.get('note', '')
    if not isinstance(incoming, str) or not isinstance(note, str) or len(note) > 8192:
        raise ValueError('输入格式不正确或批注过长。')
    incoming = incoming.strip()
    url = checked_share_url(incoming)
    if fixture is not None:
        info = offline_metadata(fixture)
    else:
        material.report("metadata")
        url = resolve_share(url, engine.MOBILE_USER_AGENT)
        info = engine.extract_metadata(url)
        final = info.get('webpage_url')
        if final and get_platform(final) == get_platform(url):
            url = checked_share_url(final)
    info['shared_url'] = incoming
    if visual:
        if not os.environ.get('INSPIRATION_VISION_MODEL'):
            raise ValueError('请在电脑的「本地模型」中准备画面模型。')
        if info.get('article_paragraphs'):
            raise ValueError('公众号文章不含视频画面。')
        if info.get('post_images'):
            _, body = engine.image_post_markdown(url, info, note, False, visual_only=True)
        else:
            body = '\n'.join(engine.visual_reference_lines(url, info, note))
        return {'status': 'ready', 'markdown': body}
    if info.get('article_paragraphs'):
        material.report('article')
        title, markdown = engine.article_markdown(url, info, note, '手动分享')
    elif info.get('post_images'):
        material.report('images')
        title, markdown = engine.image_post_markdown(url, info, note, False)
    else:
        material.report('subtitles')
        if transcript:
            cues, source = [transcript], '原文'
        else:
            cues, source = engine.subtitle_cues(info)
        if not cues:
            if fixture is not None:
                raise ValueError('离线样本没有可用的内嵌中文字幕。')
            material.report('speech')
            cues, source = engine.audio_transcription(info)
        title, markdown = engine.markdown(url, info, cues, source, note, '手动分享',
                                          visual_capture=False)
    result = {'status': 'ready', 'title': title, 'markdown': markdown}
    if info.get('_cover'):
        result['cover'] = info['_cover']
    if info.get('_images'):
        result['images'] = info['_images']
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--fixture', type=Path, nargs='?', const=SAMPLE)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--enrich', action='store_true')
    modes.add_argument('--visual', action='store_true')
    modes.add_argument('--digest', action='store_true')
    args = parser.parse_args()
    if args.fixture:
        os.environ.pop('INSPIRATION_TEXT_MODEL', None)
        os.environ.pop('INSPIRATION_VISION_MODEL', None)
    try:
        if not args.fixture:
            material.enable_local_models(engine.preview_runtime())
        limit = 2_097_152 if args.enrich or args.digest else 65_536
        data = sys.stdin.buffer.read(limit+1)
        if len(data) > limit:
            raise ValueError('收藏内容超出长度限制。')
        request = json.loads(data.decode('utf-8-sig'))
        basis = None
        if args.enrich or args.digest:
            basis = request.pop('transcript')
            if not isinstance(basis, str) or not basis.strip() or args.fixture:
                raise ValueError('未找到可整理的正文。')
        if args.digest:
            if not os.getenv('INSPIRATION_TEXT_MODEL'):
                raise ValueError('请在电脑的「本地模型」中准备概要模型。')
            original = material.clean(request.get('original'), 256)
            title, summary, bullets, ok = material.digest(basis.splitlines(), original)
            if not ok:
                raise ValueError('本地模型没有生成完整的概要和大纲，请重试。')
            response = {'status': 'ready', 'title': title,
                        'markdown': '\n'.join(material.digest_lines(summary, bullets))}
        else:
            response = process(request, args.fixture, transcript=basis, visual=args.visual)
        output = json.dumps(response, ensure_ascii=False, allow_nan=False).encode('utf-8')
    except (ValueError, TypeError, KeyError, AttributeError, IndexError, RecursionError,
            OSError, subprocess.SubprocessError) as exc:
        # Never send stderr, headers, input text or local paths to the peer.
        message = '未获取完整内容，请保留链接并稍后重试。'
        if type(exc) is ValueError and str(exc).endswith('。') and len(str(exc)) < 100:
            message = str(exc)
        elif isinstance(exc, subprocess.TimeoutExpired):
            message = '本机处理超时，请稍后重试。'
        elif isinstance(exc, json.JSONDecodeError):
            message = '未能读取输入或平台返回的数据。'
        output = json.dumps({'status': 'retry', 'message': message}, ensure_ascii=False).encode('utf-8')
    sys.stdout.buffer.write(output + b'\n')


if __name__ == '__main__':
    main()
