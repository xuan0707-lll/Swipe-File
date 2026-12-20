"""Windows text and vision inference via the app-managed llama.cpp programs.

Same contract as the Mac summarize.py / describe_frames.py: chat messages in,
generated text out. Prompts are written to UTF-8 files so Chinese text never
depends on the console code page, and the programs run without a shell.
"""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import uuid

import windows_audio

PROGRAMS = {'llama-completion': 'INSPIRATION_LLAMA_COMPLETION', 'llama-mtmd-cli': 'INSPIRATION_LLAMA_MTMD'}
OUTLINE_TOKENS = 1200
VISUAL_TOKENS = 650


def executable(name):
    setting = PROGRAMS[name]
    override = os.environ.get(setting)
    if override:
        path = Path(override)
    elif windows_audio._root() is not None:
        path = windows_audio._root() / 'bin' / (name + '.exe')
    else:
        import models
        folder = models.windows_manifest()['downloads']['llama-cpp']['into']
        if folder not in ('llama', 'llama-portable'):
            raise ValueError('本机工具安装目录无效。')
        path = models.windows_runtime() / folder / (name + '.exe')
    if (not path.is_absolute() or path.suffix.lower() != '.exe'
            or not path.is_file() or not os.access(path, os.X_OK)):
        raise ValueError(f'缺少 {name}.exe，请在「本地模型」中下载本机工具。')
    return str(path)


def _plain(text):
    # Transcripts and user intent are data. Break up anything the tokenizer
    # would read as a chat or media control marker.
    return text.replace('<|', '<​|').replace('<__media__>', '<​__media__>')


def chat_prompt(messages):
    """Qwen3 chat template with thinking disabled, matching apply_chat_template(enable_thinking=False)."""
    turns = ''.join(f'<|im_start|>{m["role"]}\n{_plain(m["content"])}<|im_end|>\n' for m in messages
                    if m['role'] in ('system', 'user'))
    return turns + '<|im_start|>assistant\n<think>\n\n</think>\n\n'


def _ascii_alias(path, folder, *, windows=None):
    """Create a temporary ASCII filename in folder when path is non-ASCII on Windows."""
    source = path if isinstance(path, Path) else Path(path)
    is_win = os.name == 'nt' if windows is None else windows
    if not is_win or str(source).isascii():
        return str(source), None
    candidate = Path(folder) / ('model-' + uuid.uuid4().hex + source.suffix.lower())
    try:
        os.link(source, candidate)
        return candidate.name, candidate
    except OSError:
        with source.open('rb') as src, candidate.open('xb') as dest:
            shutil.copyfileobj(src, dest, 1024 * 1024)
        return candidate.name, candidate


def _run(command, prompt, folder, timeout):
    path = Path(folder) / 'prompt.txt'
    path.write_text(prompt, encoding='utf-8')
    try:
        return subprocess.run([*command, '-f', path.name], cwd=folder, shell=False,
                              stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout, check=True)
    except subprocess.TimeoutExpired:
        raise ValueError('本地文字或画面模型处理超时，请稍后重试。') from None
    except subprocess.CalledProcessError:
        raise ValueError('本地文字或画面模型运行失败，请检查模型文件是否完整。') from None
    except OSError:
        raise ValueError('无法运行 llama.cpp，请检查本机工具是否完整。') from None
    finally:
        path.unlink(missing_ok=True)


def _text(result):
    text = result.stdout.decode('utf-8', errors='replace')
    return re.sub(r'\s*\[end of text\]\s*$', '', text).strip()


def _hit_limit(result, limit):
    runs = re.findall(rb'eval time =.*?/\s*(\d+) (?:runs|tokens)', result.stderr)
    return bool(runs) and int(runs[-1]) >= limit - 1


def outline(model, messages):
    cli = executable('llama-completion')
    with tempfile.TemporaryDirectory() as folder:
        model_arg, alias = _ascii_alias(model, folder)
        try:
            result = _run([cli, '-m', model_arg, '-n', str(OUTLINE_TOKENS), '-c', '8192', '--temp', '0',
                           '-no-cnv', '--no-display-prompt'], chat_prompt(messages), folder, 180)
        finally:
            if alias is not None:
                alias.unlink(missing_ok=True)
    return _text(result)


def projector(model):
    """The mmproj published next to the language model: mmproj-<model name without quantization>-*.gguf."""
    model = Path(model)
    override = os.environ.get('INSPIRATION_VISION_MMPROJ')
    if override:
        candidates = [Path(override)]
    else:
        stem = model.stem.rsplit('-', 1)[0]
        candidates = sorted(model.parent.glob(f'mmproj-{stem}-*.gguf'))
    found = [p for p in candidates if p.is_absolute() and p.is_file() and p.stat().st_size]
    if len(found) != 1:
        raise ValueError('缺少画面模型的视觉投影文件，请在「本地模型」中重新下载画面模型。')
    return found[0]


def describe(model, prompt, frames):
    cli = executable('llama-mtmd-cli')
    mmproj = projector(model)
    frames = [Path(frame) for frame in frames]
    folder = frames[0].parent if frames else None
    if not frames or any(f.parent != folder or not f.is_file() for f in frames):
        raise ValueError('画面帧不完整。')
    # Relative names keep non-ASCII parent folders out of the file arguments.
    # Current llama-mtmd-cli keeps only the last of repeated --image flags; it takes one list.
    if any(',' in frame.name for frame in frames):
        raise ValueError('画面帧不完整。')
    images = ['--image', ','.join(frame.name for frame in frames)]
    aliases = []
    try:
        model_arg, model_alias = _ascii_alias(model, folder)
        if model_alias is not None:
            aliases.append(model_alias)
        mmproj_arg, mmproj_alias = _ascii_alias(mmproj, folder)
        if mmproj_alias is not None:
            aliases.append(mmproj_alias)
        result = _run([cli, '-m', model_arg, '--mmproj', mmproj_arg, *images,
                       '-n', str(VISUAL_TOKENS), '-c', '8192', '--temp', '0'], _plain(prompt), folder, 150)
    finally:
        for alias in aliases:
            alias.unlink(missing_ok=True)
    if _hit_limit(result, VISUAL_TOKENS):
        raise ValueError('画面描述未在生成上限内结束。')
    return _text(result)
