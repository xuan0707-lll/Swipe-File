"""Apple Silicon model inventory. Only --install makes network requests.

The inference worker imports the read-only resolution helpers in this module.
No user-supplied URLs, paths, prompts, tokens or media enter the installer.
"""
import argparse
import errno
import hashlib
import http.client
import json
import os
from pathlib import Path
import platform
import shutil
import socket
import ssl
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

ROOT = Path(__file__).resolve().parent
SUPPORT = Path.home() / 'Library/Application Support/InspirationInboxNext'
RUNTIME = SUPPORT / 'Runtime'
CACHE = Path.home() / '.cache/huggingface/hub'
# Immutable public Hugging Face revisions. Only weights, configuration and
# tokenizers are downloaded. No repository code, scripts or pickled weights.
PACKAGES = {
    # The pinned MLX inference path uses safetensors. PyTorch is needed by
    # the separate torch_whisper converter, which this app never imports.
    'speech': ('mlx==0.33.0', 'numpy==2.5.5', 'numba==0.68.1', 'scipy==1.18.1',
               'tqdm==4.70.2', 'more-itertools==11.2.1', 'tiktoken==0.14.0', 'huggingface-hub==2.8.0'),
    'text': ('mlx-lm==0.32.2', 'mlx==0.33.0', 'transformers==5.27.1'),
    'vision': ('mlx-vlm==0.8.5', 'mlx-lm==0.32.2', 'mlx==0.33.0', 'transformers==5.27.1'),
}
MODULES = {
    'speech': ('mlx_whisper', 'mlx', 'numpy'),
    'text': ('mlx_lm', 'mlx', 'transformers'),
    'vision': ('mlx_vlm', 'mlx', 'transformers'),
}

MODELS = {
    'speech': ('whisper-large-v3-turbo', 'a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb', {
        'config.json': (268, 'b34fc29e4e11e0a25e812775dd67f4dd16fc2c8eb43d28ae25ff7d660ecb6379'),
        'weights.safetensors': (1613977612, '951ed3fc1203e6a62467abb2144a96ce7eafca8fa77e3704fdb8635ff3e7f8a6'),
    }),
    'text': ('Qwen3-1.7B-4bit', '3b1b1768f8f8cf8351c712464f906e86c2b8269e', {
        'added_tokens.json': (707, 'c0284b582e14987fbd3d5a2cb2bd139084371ed9acbae488829a1c900833c680'),
        'config.json': (937, '507a6701220524eb8b283425bf0856a9ae4f21f4052e563896ddd668994b1dc7'),
        'merges.txt': (1671853, '8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5'),
        'model.safetensors': (968080210, '2d1af68f9a8de884fdd5b2966832828be457441d1ec1dab0ba2bcd38315c7552'),
        'model.safetensors.index.json': (49731, '1e3058d4ba4b04e4de35b74467725cbef90ff022198404218e48f21adc9cfa15'),
        'special_tokens_map.json': (613, '76862e765266b85aa9459767e33cbaf13970f327a0e88d1c65846c2ddd3a1ecd'),
        'tokenizer.json': (11422654, 'aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4'),
        'tokenizer_config.json': (9706, '253153d0738ceb4c668d2eff957714dd2bea0b56de772a9fdccd96cbf517e6a0'),
        'vocab.json': (2776833, 'ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910'),
    }),
    'vision': ('Qwen3-VL-2B-Instruct-4bit', '9c4f5209e57b31f4b9dfba735de3fb983739c9cc', {
        'added_tokens.json': (707, 'c0284b582e14987fbd3d5a2cb2bd139084371ed9acbae488829a1c900833c680'),
        'chat_template.jinja': (5292, '3636d0f0bd6bef02654cdffdc447b79cb2cef8ab02cc75267345946291a489e4'),
        'chat_template.json': (5502, '6f8a6a55027e3da5160105556cda5dd69f6423f1c32645f6730d32de7773d0c4'),
        'config.json': (7137, '6e992843f82cbaf02e8eae2f1c803f8a56f70951fa8a1f30fc1bf8d9ec2d7ec3'),
        'generation_config.json': (269, '1e241830b48b397cb0900101421df5450baddc7adf01e5fc86b5615865f3bae4'),
        'merges.txt': (1671853, '8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5'),
        'model.safetensors': (1782040921, '4750d95a2162829e127a94e83ac350d498d02070aab216c4687da48804a06ffb'),
        'model.safetensors.index.json': (82780, '30ba24b1c93436450f2e202de402058ecea7417cf66785d4c73e52d1575e6d97'),
        'preprocessor_config.json': (782, '93585062a80db5e8ca038efc7726a3e6411d9db948472d81d63c6303993be8c5'),
        'special_tokens_map.json': (613, '76862e765266b85aa9459767e33cbaf13970f327a0e88d1c65846c2ddd3a1ecd'),
        'tokenizer.json': (11422654, 'aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4'),
        'tokenizer_config.json': (5445, '81ec7bb9530159b326c0bef1d0b6c33d392090524014ea3f0123a3c1eb9c2af5'),
        'video_preprocessor_config.json': (817, '59c5c9eb52182eb14c06ffb10ca9effd29adce5f238a95de23ca14a38dbd2cb1'),
        'vocab.json': (2776833, 'ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910'),
    }),
}


def configured_runtime():
    # Source-only development runtimes must not follow the builder's home
    # directory when this worker is copied into a portable app.
    return ROOT.parent / '.runtime'


def model_dir(kind):
    model, revision, _ = MODELS[kind]
    return SUPPORT / 'Models' / model / revision


def local_model(kind, runtime):
    model, revision, files = MODELS[kind]
    local = model_dir(kind)
    base = CACHE / ('models--mlx-community--' + model) / 'snapshots'
    paths = [local, base / revision]
    if kind == 'speech':
        paths.insert(0, runtime / 'whisper-model')
    else:
        override = os.environ.get('INSPIRATION_' + kind.upper() + '_MODEL')
        if override and Path(override).is_absolute():
            paths.insert(0, Path(override))
    if base.is_dir():
        paths.extend(base.glob('*'))
    for path in paths:
        try:
            if not path.is_dir():
                continue
            # Downloaded models are published one validated file at a time.
            if path in (local, base / revision):
                if all((path / f).stat().st_size == size for f, (size, _) in files.items()):
                    return path
                continue
            minimum = ['config.json', 'weights.safetensors'] if kind == 'speech' else [
                'config.json', 'tokenizer.json', 'tokenizer_config.json', 'model.safetensors']
            if kind == 'vision':
                minimum.append('preprocessor_config.json')
            if all((path / f).is_file() and (path / f).stat().st_size for f in minimum):
                return path
        except OSError:
            continue
    return None


def interpreter(kind, runtime):
    override = os.environ.get('INSPIRATION_MLX_PYTHON')
    group = 'whisper' if kind == 'speech' else 'analysis'
    shared = RUNTIME / 'mlx'
    choices = []
    if (shared / ('.ready-' + kind)).is_file():
        choices.append(shared / 'bin/python')
    choices.extend([RUNTIME / kind / 'bin/python', runtime / group / 'bin/python'])
    if kind == 'text':
        choices.append(RUNTIME / 'vision/bin/python')
    if override and Path(override).is_absolute():
        choices.insert(0, Path(override))
    return next((p for p in choices if p.is_file() and os.access(p, os.X_OK)
                 and (p.parent.parent.parent != RUNTIME or (p.parent.parent / '.installed').is_file())), None)


def has_packages(kind, runtime):
    python = interpreter(kind, runtime)
    if not python:
        return False
    # Check module availability without allocating GPU memory or loading weights.
    try:
        code = ('import importlib.util,sys;'
                'sys.exit(not all(importlib.util.find_spec(k) for k in sys.argv[1:]))')
        result = subprocess.run([python, '-IB', '-c', code, *MODULES[kind]], timeout=8,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return result.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def uv_binary():
    candidates = [RUNTIME / 'tools/bin/uv', Path.home() / '.local/bin/uv',
                  Path('/opt/homebrew/bin/uv'), Path('/usr/local/bin/uv')]
    return next((p for p in candidates if p.is_file() and os.access(p, os.X_OK)), None)


def media_tool(name):
    if name not in ('yt-dlp', 'ffmpeg'):
        return None
    folder = RUNTIME / 'media'
    if name == 'ffmpeg':
        binary = next((folder / 'lib').glob('python*/site-packages/imageio_ffmpeg/binaries/ffmpeg-*'), None)
    else:
        binary = folder / 'bin/yt-dlp'
    if binary and binary.is_file() and os.access(binary, os.X_OK):
        return str(binary)


def has_media():
    folder = os.environ.get('INSPIRATION_MEDIA_ROOT')
    if folder:
        return Path(folder).is_absolute() and all(
            os.access(Path(folder) / 'bin' / name, os.X_OK) for name in ('ffmpeg', 'yt-dlp'))
    return all(media_tool(name) or os.access(ROOT / '.tools' / name, os.X_OK)
               or os.access(Path.home() / '.local/bin' / name, os.X_OK) or shutil.which(name)
               for name in ('ffmpeg', 'yt-dlp'))


def inventory():
    runtime = configured_runtime()
    models = {}
    media = has_media()
    for kind, (name, _, files) in MODELS.items():
        present = local_model(kind, runtime) is not None
        packages = has_packages(kind, runtime)
        size = sum(n for n, _ in files.values())
        # Include space for venv + installation cache and scratch space.
        needed = (0 if present else size) + (0 if packages else 2_000_000_000)
        if not media:
            needed += 300_000_000
        models[kind] = dict(name=name, size=size, present=present, packages=packages,
                            ready=present and packages and media, needed=needed)
    return dict(models=models, media=media, uv=uv_binary() is not None,
                supported=sys.platform == 'darwin' and platform.machine() == 'arm64',
                free=shutil.disk_usage(Path.home()).free)


def emit(**event):
    # Isolated Python ignores PYTHONIOENCODING. Keep JSON portable on legacy pipes.
    print(json.dumps(event, ensure_ascii=True), flush=True)


class SetupError(Exception):
    pass


def run(command):
    try:
        subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=1800, check=True,
                       env={**os.environ, 'UV_NO_CONFIG': '1', 'UV_NO_PROGRESS': '1'})
    except (OSError, subprocess.SubprocessError):
        raise SetupError('运行环境安装未完成。请检查磁盘空间及到 PyPI 和 GitHub 的网络连接，再点重试。') from None


def ensure_python(kind, packages):
    uv = uv_binary()
    if not uv:
        emit(message='正在准备安装工具 uv')
        run([sys.executable, '-IBm', 'pip', '--isolated', 'install',
             '--disable-pip-version-check', '--no-cache-dir', '--no-input', '--only-binary=:all:',
             '--target', str(RUNTIME / 'tools'), 'uv==0.12.17'])
        uv = uv_binary()
        if not uv:
            raise SetupError('没有找到 uv。请在终端安装 uv 后重新检查。')
    env = RUNTIME / ('mlx' if kind in PACKAGES else kind)
    python = env / 'bin/python'
    if not python.is_file():
        emit(message='正在为灵感库准备 Python 3.13')
        run([uv, 'venv', '--python', '3.13', '--managed-python', str(env)])
    emit(message='正在安装媒体工具' if kind == 'media' else '正在安装本地推理组件')
    install = [uv, 'pip', 'install', '--no-cache', '--python', str(python)]
    if kind in PACKAGES:
        # Keep earlier components pinned when adding a later one. Never mark
        # an interrupted install ready or touch old per-model environments.
        requested = {kind}
        requested.update(k for k in PACKAGES if (env / ('.ready-' + k)).is_file())
        packages = sorted({spec for k in requested for spec in PACKAGES[k]})
    run([*install, *packages])
    if kind in PACKAGES:
        if 'speech' in requested:
            run([*install, '--no-deps', 'mlx-whisper==0.4.3'])
        run([str(python), '-IB', '-c', 'import ' + ','.join(MODULES[kind])])
        (env / ('.ready-' + kind)).touch()
        if kind == 'vision':
            (env / '.ready-text').touch()
    (env / '.installed').touch()


class ModelRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urlsplit(newurl)
        host = target.hostname or ''
        if target.scheme != 'https' or target.port not in (None, 443) or target.username or (
                host != 'huggingface.co' and not host.endswith(('.huggingface.co', '.hf.co'))):
            raise SetupError('模型下载地址发生了变化，已停止下载。请检查版本更新。')
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def download(kind):
    name, revision, files = MODELS[kind]
    folder = model_dir(kind)
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    total = sum(size for size, _ in files.values())
    done, last = 0, 0
    for filename, (size, expected) in files.items():
        target = folder / filename
        partial = folder / (filename + '.part')
        if partial.is_symlink() or target.is_symlink():
            raise SetupError('模型文件不可为链接。请检查模型存放目录。')
        if target.is_file() and target.stat().st_size == size:
            done += size
            continue
        offset = partial.stat().st_size if partial.exists() else 0
        if offset > size:
            offset = 0
        emit(message='正在下载模型', done=done + offset, total=total)
        if offset < size:
            url = f'https://huggingface.co/mlx-community/{name}/resolve/{revision}/{filename}'
            headers = {'Range': f'bytes={offset}-'} if offset else {}
            request = Request(url, headers=headers)
            with build_opener(ModelRedirects()).open(request, timeout=45) as response:
                if response.status == 200:
                    offset = 0
                elif response.status != 206 or not response.headers.get('Content-Range', '').startswith(f'bytes {offset}-'):
                    raise SetupError('暂时无法继续下载，请稍后重试。')
                with partial.open('ab' if offset else 'wb') as f:
                    while offset < size:
                        chunk = response.read(min(1024 * 1024, size-offset))
                        if not chunk:
                            raise SetupError('下载中断，已保留进度。请检查网络后点重试。')
                        f.write(chunk)
                        offset += len(chunk)
                        if time.monotonic() - last > 0.25:
                            last = time.monotonic()
                            emit(message='正在下载模型', done=done + offset, total=total)
        emit(message='正在校验文件', done=done + size, total=total)
        sha = hashlib.sha256()
        with partial.open('rb') as incoming:
            for chunk in iter(lambda: incoming.read(1024 * 1024), b''):
                sha.update(chunk)
        if sha.hexdigest() != expected:
            partial.unlink()
            raise SetupError('模型文件校验失败，未启用这次下载。请检查网络后重试。')
        os.replace(partial, target)
        done += size


def install(kind, state):
    if not state['supported']:
        raise SetupError('当前模型安装器仅支持 Apple 芯片的 Mac。')
    selected = state['models'][kind]
    if selected['ready']:
        return
    if state['free'] < selected['needed'] + 300_000_000:
        raise SetupError('可用空间不足，请先释放空间再重试。')
    RUNTIME.mkdir(parents=True, exist_ok=True, mode=0o700)
    if not state['media']:
        ensure_python('media', ['imageio-ffmpeg==0.8.2', 'yt-dlp==2026.12.12'])
    if not selected['packages']:
        ensure_python(kind, PACKAGES[kind])
    if not selected['present']:
        download(kind)
    if not inventory()['models'][kind]['ready']:
        raise SetupError('仍缺少部分本地组件，请检查运行环境并重试。')


# Windows x64: prebuilt whisper.cpp / llama.cpp, GGUF weights and media tools,
# each listed in windows_models.json with its byte size and SHA-256. Nothing is
# enabled until the whole file has been verified and moved into place.
WINDOWS_HOSTS = ('github.com', 'objects.githubusercontent.com', 'release-assets.githubusercontent.com',
                 'huggingface.co')
# Do not mix b13435's optional AVX512/AMX DLLs from a previous installation
# with the portable CPU backends. Keep existing model weights in place.
WINDOWS_FOLDERS = ('whisper', 'llama', 'llama-portable', 'media', 'models')


def windows():
    return sys.platform == 'win32'


def windows_runtime():
    override = os.environ.get('INSPIRATION_RUNTIME')
    if override and Path(override).is_absolute():
        return Path(override)
    base = os.environ.get('LOCALAPPDATA') or str(Path.home() / 'AppData' / 'Local')
    return Path(base) / 'InspirationInboxNext' / 'runtime'


def windows_manifest():
    override = os.environ.get('INSPIRATION_MODEL_MANIFEST')
    path = Path(override) if override and Path(override).is_absolute() else ROOT / 'windows_models.json'
    manifest = json.loads(path.read_text(encoding='utf-8'))
    # The desktop may select the small models used by automated checks.
    if os.environ.get('INSPIRATION_MODEL_SET') == 'ci' and 'ci_kinds' in manifest:
        manifest['kinds'] = manifest['ci_kinds']
    return manifest


def _installed(entry, runtime):
    folder = runtime / entry['into']
    if 'name' in entry:
        target = folder / entry['name']
        return target.is_file() and not target.is_symlink() and target.stat().st_size == entry['size']
    # This inventory is written only after a verified download. The wildcard
    # may select several DLLs: one surviving match cannot stand for all of them.
    record = _tool_record(entry, runtime)
    try:
        if not record.is_file() or record.is_symlink():
            return False
        files = json.loads(record.read_text(encoding='utf-8'))
        if not isinstance(files, dict) or not files:
            return False
        if any(not isinstance(name, str) or Path(name).name != name
               or not isinstance(size, int) or size <= 0 for name, size in files.items()):
            return False
        if not _covers(entry, files):
            return False
        return all((folder / name).is_file() and not (folder / name).is_symlink()
                   and (folder / name).stat().st_size == size for name, size in files.items())
    except (ValueError, OSError):
        return False


def _tool_record(entry, runtime):
    return runtime / ('installed-' + entry['sha256'] + '.json')


def _covers(entry, names):
    import fnmatch
    return all(any(fnmatch.fnmatchcase(name, Path(pattern).name) for name in names)
               for pattern in entry['extract'])


def windows_tools_ready(kind, manifest=None, runtime=None):
    manifest = manifest or windows_manifest()
    runtime = runtime or windows_runtime()
    spec = manifest['kinds'][kind]
    return (all((runtime / item).is_file() for item in spec['programs'])
            and all(_installed(manifest['downloads'][key], runtime) for key in spec['tools']))


def windows_file(kind, index=0):
    """Absolute path of an installed, verified model file for the worker, or None."""
    manifest = windows_manifest()
    runtime = windows_runtime()
    spec = manifest['kinds'][kind]
    programs = windows_tools_ready(kind, manifest, runtime)
    entries = [manifest['downloads'][key] for key in spec['models']]
    if not programs or not all(_installed(entry, runtime) for entry in entries):
        return None
    entry = entries[index]
    return runtime / entry['into'] / entry['name']


def _windows_pending(manifest, runtime, spec):
    downloads = manifest['downloads']
    keys = dict.fromkeys([*manifest['media'], *spec['tools'], *spec['models']])
    missing_program = any(not (runtime / p).is_file() for p in spec['programs'])
    return [k for k in keys if not _installed(downloads[k], runtime)
            or (k in spec['tools'] and missing_program)]


def _remaining_space(runtime, key, entry):
    # A resumed file is already reflected in free space. Still reserve the
    # staging space for a ZIP until the verified tools are installed.
    partial = runtime / 'downloads' / (key + '.part')
    cached = partial.stat().st_size if not partial.is_symlink() and partial.is_file() else 0
    size = entry['size']
    return (3 if 'extract' in entry else 1) * size - (cached if cached <= size else 0)


def windows_inventory():
    manifest = windows_manifest()
    runtime = windows_runtime()
    downloads = manifest['downloads']
    media_missing = [k for k in manifest['media'] if not _installed(downloads[k], runtime)]
    models = {}
    for kind, spec in manifest['kinds'].items():
        files = [downloads[k] for k in spec['models']]
        pending = _windows_pending(manifest, runtime, spec)
        present = not any(k in pending for k in spec['models'])
        packages = not any(k in pending for k in spec['tools'])
        size = sum(entry['size'] for entry in files)
        needed = sum(_remaining_space(runtime, k, downloads[k]) for k in pending)
        models[kind] = dict(name=spec['name'], size=size, present=present, packages=packages,
                            ready=present and packages and not media_missing, needed=needed)
    existing = next(p for p in (runtime, *runtime.parents) if p.exists())
    return dict(models=models, media=not media_missing, uv=True,
                supported=platform.machine().upper() in ('AMD64', 'X86_64'),
                free=shutil.disk_usage(existing).free)


class WindowsRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urlsplit(newurl)
        host = target.hostname or ''
        if (target.scheme != 'https' or target.port not in (None, 443) or target.username
                or not (host in WINDOWS_HOSTS or host.endswith(('.huggingface.co', '.hf.co')))):
            raise SetupError('下载地址发生了变化，已停止下载。请检查版本更新。')
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _transfer(entry, partial, progress, restart):
    size = entry['size']
    offset = partial.stat().st_size if not restart and partial.is_file() else 0
    if offset > size:
        partial.unlink()
        offset = 0
    progress(offset)
    if offset < size:
        headers = {'Range': f'bytes={offset}-'} if offset else {}
        with build_opener(WindowsRedirects()).open(Request(entry['url'], headers=headers), timeout=45) as response:
            if response.status == 200:
                offset = 0
            elif response.status != 206 or not response.headers.get('Content-Range', '').startswith(f'bytes {offset}-'):
                raise SetupError('服务器返回了错误的下载区间，请稍后重试。')
            with partial.open('ab' if offset else 'wb') as handle:
                while offset < size:
                    chunk = response.read(min(1024 * 1024, size - offset))
                    if not chunk:
                        raise http.client.IncompleteRead(b'')
                    handle.write(chunk)
                    offset += len(chunk)
                    progress(offset)


def _network_error(exc):
    """Never expose a signed URL, proxy settings, or local paths in the UI."""
    if isinstance(exc, HTTPError):
        if exc.fp is not None:
            exc.close()
        return f'服务器返回 HTTP {exc.code}', exc.code in (408, 500, 502, 503, 504)
    reason = exc.reason if isinstance(exc, URLError) else exc
    if isinstance(reason, ssl.SSLCertVerificationError):
        return '服务器证书验证失败，请检查系统时间和网络设置', False
    if isinstance(reason, ssl.SSLError):
        return '无法建立安全连接，请检查网络设置', False
    if isinstance(reason, socket.gaierror):
        return '无法解析下载地址，请检查网络设置', True
    if isinstance(reason, (TimeoutError, socket.timeout)):
        return '连接超时', True
    if isinstance(reason, (ConnectionError, http.client.IncompleteRead, EOFError)):
        return '网络连接中断', True
    if isinstance(exc, (URLError, http.client.HTTPException)):
        return '无法连接下载服务器，请检查网络设置', False
    return None, False


def _windows_local_error(exc):
    code = getattr(exc, 'winerror', None)
    if code in (225, 226):
        return 'Windows 安全防护拦截了文件，请核对保护历史记录。'
    if code in (32, 33):
        return '文件被占用，请等相关任务结束后重试。'
    if code == 112 or exc.errno == errno.ENOSPC:
        return '可用空间不足，请释放空间后重试。'
    if isinstance(exc, PermissionError):
        return 'Windows 拒绝了文件访问，请检查本地模型目录的读写权限后重试。'
    return f'无法读写本地文件（系统错误 {code or exc.errno or "未知"}），请检查本地模型目录。'


def _fetch(label, entry, partial, progress):
    source = 'Hugging Face' if urlsplit(entry['url']).hostname == 'huggingface.co' else 'GitHub'
    restart = False
    for attempt in range(3):
        try:
            _transfer(entry, partial, progress, restart)
            break
        except (OSError, http.client.HTTPException, EOFError) as exc:
            reason, transient = _network_error(exc)
            if not reason:
                raise
            if attempt < 2 and isinstance(exc, HTTPError) and exc.code == 416 and not restart \
                    and partial.is_file() and partial.stat().st_size:
                # Keep the old bytes until a new full response is accepted.
                restart = True
                emit(message=f'{source} 拒绝续传，正在重新下载 {label}')
                continue
            if not transient or attempt == 2:
                raise SetupError(f'从 {source} 下载时{reason}，请稍后重试。') from None
            emit(message=f'{label} 下载时{reason}，正在重连（{attempt + 1}/2）')
            time.sleep(attempt + 1)
    emit(message=f'正在校验 {label}')
    digest = hashlib.sha256()
    with partial.open('rb') as incoming:
        for chunk in iter(lambda: incoming.read(1024 * 1024), b''):
            digest.update(chunk)
    if partial.stat().st_size != entry['size'] or digest.hexdigest() != entry['sha256']:
        partial.unlink()
        raise SetupError('下载文件校验失败，未启用这次下载。请检查网络后重试。')


def _unpack(partial, entry, runtime):
    import fnmatch
    import zipfile
    folder = runtime / entry['into']
    staging = runtime / f'.staging-{entry["into"]}-{os.getpid()}'
    shutil.rmtree(staging, ignore_errors=True)
    staging.mkdir(parents=True)
    try:
        with zipfile.ZipFile(partial) as archive:
            chosen = {}
            for info in archive.infolist():
                parts = info.filename.replace('\\', '/').split('/')
                if (info.is_dir() or '..' in parts or info.filename.startswith(('/', '\\')) or ':' in info.filename
                        or not any(fnmatch.fnmatchcase(info.filename, p) for p in entry['extract'])):
                    continue
                chosen[parts[-1]] = info
            if not chosen or not _covers(entry, chosen) or any(not i.file_size for i in chosen.values()):
                raise SetupError('下载的工具包内容不完整，未启用。请稍后重试。')
            for name, info in chosen.items():
                with archive.open(info) as source, (staging / name).open('wb') as target:
                    shutil.copyfileobj(source, target, 1024 * 1024)
        folder.mkdir(parents=True, exist_ok=True)
        # Libraries first; a program only appears once everything it loads is in place.
        for name in sorted(chosen, key=lambda n: n.lower().endswith('.exe')):
            os.replace(staging / name, folder / name)
        record = staging / 'installed.json'
        record.write_text(json.dumps({k: info.file_size for k, info in chosen.items()}), encoding='utf-8')
        os.replace(record, _tool_record(entry, runtime))
    except (zipfile.BadZipFile, EOFError, ValueError):
        raise SetupError('工具包无法解压，未启用这次下载。请重试。') from None
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    partial.unlink()


def windows_install(kind, state):
    if not state['supported']:
        raise SetupError('Windows 版本机模型仅支持 x64 电脑。')
    if state['models'][kind]['ready']:
        return
    if state['free'] < state['models'][kind]['needed'] + 300_000_000:
        raise SetupError('可用空间不足，请先释放空间再重试。')
    manifest = windows_manifest()
    runtime = windows_runtime()
    downloads = manifest['downloads']
    spec = manifest['kinds'][kind]
    keys = _windows_pending(manifest, runtime, spec)
    total = sum(downloads[k]['size'] for k in keys)
    folder = runtime / 'downloads'
    folder.mkdir(parents=True, exist_ok=True)
    done, last = 0, 0.0
    for key in keys:
        entry = downloads[key]
        if entry['into'] not in WINDOWS_FOLDERS or '/' in entry.get('name', '') or '\\' in entry.get('name', ''):
            raise SetupError('下载清单无效，请重新安装应用。')
        if key == 'whisper-cpp':
            label = '语音转写组件（whisper-cli.exe）'
        elif entry['into'] == 'models':
            label = f'模型文件 {key}'
        else:
            label = key
        message = f'正在下载 {label}'
        partial = folder / (key + '.part')
        if partial.is_symlink():
            raise SetupError('下载文件不可为链接。请检查本机目录。')

        def progress(offset, force=False):
            nonlocal last
            if force or time.monotonic() - last > 0.25 or offset == 0:
                last = time.monotonic()
                emit(message=message, done=done + offset, total=total)
        try:
            _fetch(label, entry, partial, progress)
            emit(message=f'正在安装 {label}', done=done + entry['size'], total=total)
            if 'extract' in entry:
                _unpack(partial, entry, runtime)
            else:
                target = runtime / entry['into'] / entry['name']
                target.parent.mkdir(parents=True, exist_ok=True)
                os.replace(partial, target)
        except OSError as exc:
            raise SetupError(f'准备 {label} 时{_windows_local_error(exc)}') from None
        except SetupError as exc:
            raise SetupError(f'{label} 准备失败，{exc}') from None
        done += entry['size']
    if not windows_inventory()['models'][kind]['ready']:
        raise SetupError('仍缺少部分本地组件，请重试。')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--install', choices=MODELS.keys())
    args = parser.parse_args()
    try:
        result = windows_inventory() if windows() else inventory()
        if args.install and windows():
            windows_install(args.install, result)
            result = windows_inventory()
        elif args.install:
            install(args.install, result)
            result = inventory()
        emit(**result)
    except SetupError as exc:
        emit(error=str(exc))
        return 1
    except (OSError, ValueError, EOFError, http.client.HTTPException) as exc:
        if windows() and isinstance(exc, OSError):
            emit(error=_windows_local_error(exc))
        else:
            emit(error='模型准备中断，请检查网络、可用空间和本地目录权限后重试。')
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
