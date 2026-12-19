"""Windows image text via the system OCR (windows_ocr.ps1). Same results as read_frames.swift.

The worker passes only its own temporary image files. No shell, no profile scripts.
"""
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parent
SCRIPT = ROOT / 'windows_ocr.ps1'
CJK = r'[\u3000-\u303f\u3400-\u9fff\uf900-\ufaff\uff00-\uffef]'
MISSING_LANGUAGE = '系统缺少中文（简体）文字识别语言，请在 Windows 设置的「时间和语言 > 语言和区域」中添加中文（简体）后重试。'


def powershell():
    override = os.environ.get('INSPIRATION_POWERSHELL')
    root = os.environ.get('SystemRoot') or r'C:\Windows'
    path = Path(override) if override else Path(root) / 'System32' / 'WindowsPowerShell' / 'v1.0' / 'powershell.exe'
    if (not path.is_absolute() or path.name.lower() != 'powershell.exe'
            or not path.is_file() or not os.access(path, os.X_OK)):
        raise ValueError('找不到 Windows PowerShell，无法识别图片文字。')
    return str(path)


def joined(text):
    # The engine separates every Chinese character with a space. Keep spaces
    # between Latin words and around Latin text, as the Mac recognizer does.
    text = ' '.join(text.split())
    return re.sub(rf'(?<={CJK}) (?={CJK}|\d)|(?<=\d) (?={CJK})', '', text)


def recognize(paths):
    """Per image, a list of (text, relative height), or None if that image could not be read."""
    command = [powershell(), '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
               '-File', str(SCRIPT), *map(str, paths)]
    try:
        result = subprocess.run(command, shell=False, stdin=subprocess.DEVNULL, capture_output=True,
                                timeout=30 + 60 * len(paths), check=True)
        data = json.loads(result.stdout.decode('ascii'))
        if data['language'] is False:
            raise LookupError
        pages = data['pages']
        if len(pages) != len(paths):
            raise ValueError
        return [[(joined(line['text']), float(line['height'])) for line in page['lines']]
                if page.get('ok') else None for page in pages]
    except LookupError:
        raise ValueError(MISSING_LANGUAGE) from None
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, UnicodeDecodeError):
        raise ValueError('图片文字识别未完成，请保留链接稍后重试。') from None


def read(paths, strict=False, headline=False):
    pages = []
    for page in recognize(paths):
        if page is None:
            if strict:
                raise ValueError('图片文字识别未完成，请保留链接稍后重试。')
            page = []
        if headline:
            # Same rule as read_frames.swift --headline: prominent lines in reading order,
            # skipping small handles and interface labels.
            page = [(text, height) for text, height in page
                    if height >= 0.035 and any(c.isalpha() for c in text)
                    and not text.startswith('@') and len(text) <= 60]
            largest = max((height for _, height in page), default=0)
            page = [item for item in page if item[1] >= 0.54 * largest][:5]
        pages.append([text for text, _ in page if text])
    return pages
