"""Windows voice recognition via a separately provisioned local whisper.cpp CLI.

The desktop owns the executable paths. No settings, arguments or URLs from the
wire are passed to the recognizer. The input files are the worker's WAV chunks.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import shutil
import uuid

ROOT = Path(__file__).resolve().parent
MODELS = ('ggml-large-v3-turbo.bin', 'ggml-large-v3-turbo-q5_0.bin')
TOOLS = {'whisper-cli': 'INSPIRATION_WHISPER_CLI',
         'ffmpeg': 'INSPIRATION_FFMPEG', 'yt-dlp': 'INSPIRATION_YT_DLP'}
SPEECH_SETUP = '请在电脑端灵感库的「设置 → 本地模型 → 语音转写」中按提示完成安装，显示「已就绪」后重试。'


def _root():
    return Path(os.environ['INSPIRATION_MEDIA_ROOT']) if os.environ.get('INSPIRATION_MEDIA_ROOT') else None


def _default(name):
    """The hand-provisioned folder if configured, else the app-managed runtime."""
    root = _root()
    if root is not None:
        return root / 'bin' / (name + '.exe')
    import models
    folder = 'whisper' if name == 'whisper-cli' else 'media'
    return models.windows_runtime() / folder / (name + '.exe')


def executable(name):
    """Require a real executable. Never search the current directory or run .bat scripts."""
    setting = TOOLS[name]
    override = os.environ.get(setting)
    path = Path(override) if override else _default(name)
    if (not path.is_absolute() or path.suffix.lower() != '.exe'
            or not path.is_file() or not os.access(path, os.X_OK)):
        if not override and _root() is None:
            component = '语音转写组件' if name == 'whisper-cli' else '媒体处理组件'
            raise ValueError(f'电脑无法使用{component} {name}.exe。{SPEECH_SETUP}')
        raise ValueError(f'找不到可用的 {name}.exe，请核对 {setting}。')
    return str(path)


def model_file():
    override = os.environ.get('INSPIRATION_WHISPER_MODEL')
    if override:
        choices = [Path(override)]
    elif _root() is not None:
        choices = [_root() / 'models' / item for item in MODELS]
    else:
        import models
        installed = models.windows_file('speech')
        if not installed and not models.windows_tools_ready('speech'):
            raise ValueError(f'电脑上的语音转写组件不完整。{SPEECH_SETUP}')
        choices = [installed] if installed else []
    for path in choices:
        # Any multilingual ggml model may be named explicitly (automated checks use a small one).
        allowed = path.name.lower() in MODELS or bool(
            re.fullmatch(r'ggml-(?!.*\.en[.-])[\w.-]+\.bin', path.name.lower()))
        if (path.is_absolute() and allowed and path.is_file()
                and path.stat().st_size > 0 and os.access(path, os.R_OK)):
            return path
    if not override and _root() is None:
        raise ValueError(f'电脑上的语音转写模型文件缺失或不可读。{SPEECH_SETUP}')
    raise ValueError('缺少多语言 ggml-large-v3-turbo 模型，请核对 INSPIRATION_WHISPER_MODEL。')


def _texts(path):
    try:
        if path.is_symlink() or path.stat().st_size > 4_000_000:
            raise ValueError
        body = json.loads(path.read_text(encoding='utf-8-sig'))
        rows = body['transcription']
        if not isinstance(rows, list) or any(not isinstance(row['text'], str) for row in rows):
            raise ValueError
        multilingual = body.get('model', {}).get('multilingual')
    except (KeyError, ValueError, TypeError, AttributeError, OSError):
        raise ValueError('whisper-cli 未生成完整可读的 JSON，请核对 CLI 和模型版本。') from None
    if multilingual is False:
        raise ValueError('当前模型仅支持英语，请使用多语言 large-v3-turbo。')
    return [row['text'] for row in rows]


def transcribe(segments, cli, model):
    # One process for the whole recording, loading large-v3-turbo only once.
    # Keep generated input/output names ASCII even on a localized Windows PC.
    directory = segments[0].parent
    command = [cli, '-m', str(model), '-l', 'zh', '-oj', '-np']
    results = []
    for index, audio in enumerate(segments):
        if audio.parent != directory or not audio.is_file() or audio.suffix.lower() != '.wav':
            raise ValueError('转写音频分段不完整。')
        prefix = f'transcript-{index:04d}'
        command += ['-f', audio.name, '-of', prefix]
        results.append(directory / (prefix + '.json'))
    # This CLI parses -m via the system ANSI code page. A Unicode model
    # path can fail even when Windows launched the executable successfully.
    alias = None
    try:
        if os.name == 'nt' and not str(model).isascii():
            candidate = directory / ('model-' + uuid.uuid4().hex + '.bin')
            try:
                os.link(model, candidate)
                alias = candidate
            except OSError:
                # Custom models can live on another volume. Never overwrite
                # an existing file, even in our private audio directory.
                with Path(model).open('rb') as src, candidate.open('xb') as dest:
                    alias = candidate
                    shutil.copyfileobj(src, dest, 1024 * 1024)
            command[2] = alias.name
        completed = subprocess.run(command, cwd=directory, shell=False,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   # ffmpeg splits into consecutive 5-minute WAVs.
                                   # The reference Windows CPU took 737s for 312s of speech.
                                   # Leave 3x real time for each full five-minute segment.
                                   stderr=subprocess.PIPE, timeout=900 * min(12, len(segments)))
    except subprocess.TimeoutExpired:
        raise ValueError('本机语音转写超时，请关闭高负载程序或分段转写。') from None
    except OSError:
        raise ValueError('无法运行 whisper-cli.exe，请检查架构、依赖库和执行权限。') from None
    finally:
        if alias is not None:
            alias.unlink(missing_ok=True)
    if completed.returncode:
        # Never echo tool output: it may include the full path and transcript.
        tail = (completed.stderr or b'')[-4096:].lower()
        reason = next((label for tag, label in (
            (b'out of memory', '可用内存不足'), (b'allocat', '内存分配失败'),
            (b'load model', '模型加载失败'), (b'open wav', '无法读取音频'),
            (b'.dll', '动态库加载失败')) if tag in tail), '请检查模型、依赖库及可用内存')
        raise ValueError(f'whisper-cli 本机转写失败（退出码 {completed.returncode}），{reason}。')
    return [text for path in results for text in _texts(path)]
