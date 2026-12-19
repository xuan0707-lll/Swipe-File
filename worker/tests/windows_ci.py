"""Real-tool checks for the Windows CI runner. Not collected by unittest discovery.

Run from the repository root on Windows after models.py --install with
INSPIRATION_MODEL_SET=ci. Each subcommand exits non-zero with a reason on failure.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.request import Request, build_opener

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import models  # noqa: E402

FUNASR_SAMPLE = ('https://isv-data.oss-cn-hangzhou.aliyuncs.com/ics/MaaS/ASR/test_audio/asr_example_zh.wav',
                 'a1bd32dc78493c123f9625a66deee562aed2895f53fbc39f2cca3be7e6f4f20f')


def check(condition, message):
    if not condition:
        sys.exit('检查失败：' + message)


def remote():
    """Production downloads not fetched in CI: confirm size and, for Hugging Face, the LFS SHA-256."""
    manifest = json.loads((ROOT / 'windows_models.json').read_text(encoding='utf-8'))
    fetched = {k for spec in manifest['ci_kinds'].values() for k in spec['tools'] + spec['models']}
    fetched |= set(manifest['media'])
    opener = build_opener(models.WindowsRedirects())
    for key, entry in manifest['downloads'].items():
        if key in fetched:
            continue
        with opener.open(Request(entry['url'], headers={'Range': 'bytes=0-0'}), timeout=60) as response:
            total = int(response.headers['Content-Range'].rsplit('/', 1)[1])
        check(total == entry['size'], f'{key} 大小 {total} 与清单 {entry["size"]} 不一致')
        print(key, 'size ok', total)
    # Hugging Face exposes the LFS SHA-256 on the unredirected response.
    from urllib.request import HTTPRedirectHandler

    class Stop(HTTPRedirectHandler):
        def redirect_request(self, *args):
            return None
    plain = build_opener(Stop())
    for key, entry in manifest['downloads'].items():
        if 'huggingface.co' not in entry['url']:
            continue
        try:
            response = plain.open(Request(entry['url'], method='HEAD'), timeout=60)
            headers = response.headers
        except Exception as error:  # urllib raises HTTPError for the 302 itself
            headers = getattr(error, 'headers', None)
        etag = (headers.get('X-Linked-ETag') or '').strip('"') if headers else ''
        check(etag == entry['sha256'], f'{key} 的 Hugging Face SHA-256 {etag} 与清单不一致')
        print(key, 'sha256 ok')


def inventory():
    output = subprocess.run([sys.executable, '-B', str(ROOT / 'models.py')], capture_output=True,
                            encoding='utf-8', check=True).stdout
    state = json.loads(output.splitlines()[-1])
    print(json.dumps(state, ensure_ascii=False))
    check(state['supported'] and state['media'], '媒体工具未就绪')
    for kind, data in state['models'].items():
        check(data['ready'], kind + ' 未就绪')


def sample(folder):
    path = Path(folder) / 'asr_example_zh.wav'
    if not path.is_file():
        with build_opener().open(FUNASR_SAMPLE[0], timeout=60) as response:
            path.write_bytes(response.read())
    check(hashlib.sha256(path.read_bytes()).hexdigest() == FUNASR_SAMPLE[1], '语音样本校验失败')
    return path


def speech(folder):
    import engine
    cues, source = engine.audio_transcription({'duration': 6}, sample(folder))
    text = ''.join(cues)
    print(source, text)
    check(len(re.findall(r'[一-鿿]', text)) >= 8, '转写没有得到足够的中文')


TRANSCRIPT = ('今天分享三个整理房间的办法。第一，先把桌面上的东西全部拿下来，只放回每天都会用的物品。'
              '第二，给每类物品固定一个位置，用完立刻放回原处，这样下次不用再找。'
              '第三，每周日晚上花十分钟检查一遍，把不需要的东西清理出去。'
              '坚持一个月之后，房间会明显变得清爽，找东西的时间也会少很多。')


def long_speech(folder):
    import time
    import engine
    import windows_audio
    import os
    seconds = int(os.getenv('SWIPE_TEST_SECONDS', '312'))
    check(seconds in (312, 1200), '无效的测试时长')
    print('Audio length in seconds', seconds, flush=True)
    audio = Path(folder) / 'long.wav'
    subprocess.run([windows_audio.executable('ffmpeg'), '-v', 'error', '-stream_loop', '-1',
                    '-i', str(sample(folder)), '-t', str(seconds), '-ar', '16000', '-ac', '1', str(audio)], check=True)
    start = time.monotonic()
    cues, source = engine.audio_transcription({'duration': seconds}, audio)
    print(source, 'elapsed seconds', round(time.monotonic() - start), 'characters', len(''.join(cues)))
    check(len(re.findall(r'[一-鿿]', ''.join(cues))) >= 50, '多段输入转写过短')


def digest():
    request = json.dumps({'url': 'https://www.bilibili.com/video/BV1xx411c7mD', 'transcript': TRANSCRIPT},
                         ensure_ascii=False)
    result = subprocess.run([sys.executable, '-B', str(ROOT / 'process.py'), '--digest'], input=request,
                            capture_output=True, encoding='utf-8', timeout=600)
    print(result.stdout)
    response = json.loads(result.stdout)
    check(response['status'] == 'ready', '概要大纲未生成：' + response.get('message', ''))
    body = response['markdown']
    summary = body.split('## 概要\n\n', 1)[1].split('\n', 1)[0]
    points = re.findall(r'^\d+\. (.+)$', body, re.M)
    check(len(re.findall(r'[一-鿿]', summary)) >= 8, '概要过短')
    check(points and all(p.rstrip('。') not in TRANSCRIPT for p in points), '大纲是原文摘录')


def vision(folder):
    import engine
    import material
    material.enable_local_models(None)
    model = os.environ.get('INSPIRATION_VISION_MODEL')
    check(model, '画面模型未就绪')
    frames = Path(folder) / 'frames'
    frames.mkdir(exist_ok=True)
    ffmpeg = str(models.windows_runtime() / 'media' / 'ffmpeg.exe')
    for index, source in enumerate(('testsrc2=size=640x360', 'smptebars=size=640x360'), 1):
        subprocess.run([ffmpeg, '-nostdin', '-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi',
                        '-i', source, '-frames:v', '1', str(frames / f'frame-{index:02d}.jpg')], check=True)
    text = engine.local_visual(model, '用简体中文写一小段（120字以内），只描述实际可见的画面与变化。',
                               sorted(frames.glob('frame-*.jpg'))).strip()
    print(text)
    check(len(re.findall(r'[一-鿿]', text)) >= 10, '画面描述为空或不是中文')


def ocr(image, expected):
    import windows_ocr
    pages = windows_ocr.read([Path(image).resolve()], strict=True)
    print(json.dumps(pages, ensure_ascii=False))
    check(expected in ''.join(pages[0]), f'识字结果中没有「{expected}」')
    headline = windows_ocr.read([Path(image).resolve()], headline=True)
    print('headline', json.dumps(headline, ensure_ascii=False))
    check(headline[0], '封面标题为空')


def ocr_missing(image):
    import windows_ocr
    try:
        windows_ocr.read([Path(image).resolve()], strict=True)
    except ValueError as error:
        print(error)
        check(str(error) == windows_ocr.MISSING_LANGUAGE, '缺少语言时提示不正确')
        return
    sys.exit('检查失败：缺少中文识别语言时没有报错')


COMMANDS = {'remote': remote, 'ocr': ocr, 'ocr-missing': ocr_missing, 'inventory': inventory, 'speech': speech, 'long_speech': long_speech, 'digest': digest, 'vision': vision}

if __name__ == '__main__':
    name, *rest = sys.argv[1:]
    COMMANDS[name](*rest)
