"""Windows tool and model downloads, exercised on a Mac with a stand-in network."""
from contextlib import redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import re
import ssl
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import material
import models
import process
import windows_audio

ALLOWED_HOSTS = ('github.com', 'huggingface.co')


def sha(data):
    return hashlib.sha256(data).hexdigest()


def archive(entries):
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, 'w') as handle:
        for name, data in entries.items():
            handle.writestr(name, data)
    return buffer.getvalue()


class Response:
    def __init__(self, body, status, headers):
        self.body, self.status, self.headers = io.BytesIO(body), status, headers

    def read(self, size=-1):
        return self.body.read(size)

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


class Network:
    """Serve fixed bodies by URL, honouring Range requests like GitHub and Hugging Face."""
    def __init__(self, files):
        self.files, self.requests = files, []

    def build_opener(self, *handlers):
        return self

    def open(self, request, timeout=None):
        url = request.full_url
        self.requests.append((url, request.get_header('Range')))
        body = self.files[url]
        ranged = request.get_header('Range')
        if ranged:
            start = int(re.fullmatch(r'bytes=(\d+)-', ranged)[1])
            return Response(body[start:], 206, {'Content-Range': f'bytes {start}-{len(body) - 1}/{len(body)}'})
        return Response(body, 200, {})


class WorkerOutputTests(unittest.TestCase):
    def test_progress_survives_legacy_windows_pipe(self):
        for encoding in ('cp1252', 'gbk'):
            sink = io.BytesIO()
            message = '正在下载模型，等待安装…'
            with io.TextIOWrapper(sink, encoding=encoding) as pipe:
                with redirect_stdout(pipe):
                    models.emit(message=message, done=7)
                result = json.loads(sink.getvalue().decode('utf-8'))
                self.assertEqual(result, {'message': message, 'done': 7})


class WindowsModelTests(unittest.TestCase):
    def setUp(self):
        location = tempfile.TemporaryDirectory(prefix='运行环境 ')
        self.addCleanup(location.cleanup)
        self.base = Path(location.name)
        self.runtime = self.base / 'runtime'
        self.bodies = {
            'whisper': archive({'Release/whisper-cli.exe': b'whisper', 'Release/ggml.dll': b'w-ggml',
                                'Release/bench.exe': b'unused', 'Release/../../escape.dll': b'x'}),
            'llama': archive({'llama-completion.exe': b'llama', 'llama-mtmd-cli.exe': b'mtmd',
                              'ggml.dll': b'l-ggml', 'llama-server.exe': b'unused'}),
            'ffmpeg': archive({'ffmpeg-9/bin/ffmpeg.exe': b'ffmpeg', 'ffmpeg-9/bin/ffplay.exe': b'unused'}),
            'yt-dlp': b'yt-dlp',
            'speech': b'whisper weights' * 50,
            'text': b'text weights' * 80,
            'vision': b'vision weights' * 40,
            'mmproj': b'projector' * 30,
        }
        def item(key, into, **extra):
            body = self.bodies[key]
            return {'url': f'https://github.com/example/{key}/releases/download/v1/{key}',
                    'size': len(body), 'sha256': sha(body), 'sha256_source': '测试', 'into': into, **extra}
        self.manifest = {
            'downloads': {
                'whisper-cpp': item('whisper', 'whisper', extract=['Release/*.dll', 'Release/whisper-cli.exe']),
                'llama-cpp': item('llama', 'llama', extract=['*.dll', 'llama-completion.exe', 'llama-mtmd-cli.exe']),
                'ffmpeg': item('ffmpeg', 'media', extract=['ffmpeg-9/bin/ffmpeg.exe']),
                'yt-dlp': item('yt-dlp', 'media', name='yt-dlp.exe'),
                'speech': item('speech', 'models', name='ggml-large-v3-turbo-q5_0.bin'),
                'text': item('text', 'models', name='Qwen3-1.7B-Q8_0.gguf'),
                'vision': item('vision', 'models', name='Qwen3VL-2B-Instruct-Q4_K_M.gguf'),
                'mmproj': item('mmproj', 'models', name='mmproj-Qwen3VL-2B-Instruct-Q8_0.gguf'),
            },
            'media': ['ffmpeg', 'yt-dlp'],
            'kinds': {
                'speech': {'name': 'whisper-large-v3-turbo-q5_0', 'tools': ['whisper-cpp'],
                           'programs': ['whisper/whisper-cli.exe'], 'models': ['speech']},
                'text': {'name': 'Qwen3-1.7B-Q8_0', 'tools': ['llama-cpp'],
                         'programs': ['llama/llama-completion.exe'], 'models': ['text']},
                'vision': {'name': 'Qwen3-VL-2B-Instruct-Q4_K_M', 'tools': ['llama-cpp'],
                           'programs': ['llama/llama-mtmd-cli.exe'], 'models': ['vision', 'mmproj']},
            },
        }
        self.manifest_path = self.base / 'manifest.json'
        self.save()
        self.network = Network({entry['url']: self.bodies[entry['url'].split('/')[4]]
                                for entry in self.manifest['downloads'].values()})
        env = {k: v for k, v in os.environ.items() if not k.startswith('INSPIRATION_')}
        env.update(INSPIRATION_RUNTIME=str(self.runtime), INSPIRATION_MODEL_MANIFEST=str(self.manifest_path))
        for context in (patch.dict(os.environ, env, clear=True),
                        patch.object(sys, 'platform', 'win32'),
                        patch('platform.machine', return_value='AMD64'),
                        patch('models.build_opener', self.network.build_opener)):
            context.start()
            self.addCleanup(context.stop)

    def save(self):
        self.manifest_path.write_text(json.dumps(self.manifest), encoding='utf-8')

    def run_cli(self, *args):
        output = io.StringIO()
        with patch.object(sys, 'argv', ['models.py', *args]), redirect_stdout(output):
            code = models.main()
        return code, [json.loads(line) for line in output.getvalue().splitlines()]

    def test_shipped_manifest_is_complete_and_pinned(self):
        manifest = json.loads((ROOT / 'windows_models.json').read_text(encoding='utf-8'))
        downloads = manifest['downloads']
        for key, entry in downloads.items():
            with self.subTest(key=key):
                url = urlsplit(entry['url'])
                self.assertEqual(url.scheme, 'https')
                self.assertIn(url.hostname, ALLOWED_HOSTS)
                self.assertNotIn('/latest/', url.path)
                if url.hostname == 'huggingface.co':
                    self.assertRegex(url.path, r'/resolve/[0-9a-f]{40}/')
                else:
                    self.assertRegex(url.path, r'/releases/download/[^/]+/')
                self.assertIsInstance(entry['size'], int)
                self.assertGreater(entry['size'], 0)
                self.assertRegex(entry['sha256'], r'^[0-9a-f]{64}$')
                self.assertTrue(entry['sha256_source'].strip())
                self.assertIn(entry['into'], ('whisper', 'llama', 'llama-portable', 'media', 'models'))
                self.assertTrue(('name' in entry) != ('extract' in entry))
        self.assertTrue(set(manifest['media']) <= set(downloads))
        for group in ('kinds', 'ci_kinds'):
            self.assertEqual(set(manifest[group]), {'speech', 'text', 'vision'})
            for kind, spec in manifest[group].items():
                self.assertTrue(set(spec['tools'] + spec['models']) <= set(downloads), kind)
        names = {downloads[k].get('name') for k in manifest['kinds']['speech']['models']}
        self.assertEqual(names, {'ggml-large-v3-turbo-q5_0.bin'})
        self.assertIn('Qwen3-1.7B', manifest['kinds']['text']['name'])
        self.assertTrue(any('mmproj' in downloads[k]['name'] for k in manifest['kinds']['vision']['models']))
        self.assertTrue(manifest['text_quantization'].strip())
        llama = downloads['llama-cpp']
        self.assertEqual(llama['into'], 'llama-portable')
        self.assertIn('ggml-cpu-haswell.dll', llama['extract'])
        self.assertIn('ggml-cpu-x64.dll', llama['extract'])
        self.assertNotIn('*.dll', llama['extract'])

    def test_inventory_on_fresh_windows_computer(self):
        code, events = self.run_cli()
        self.assertEqual(code, 0)
        state = events[-1]
        self.assertTrue(state['supported'])
        self.assertFalse(state['media'])
        self.assertIsInstance(state['free'], int)
        for kind in ('speech', 'text', 'vision'):
            data = state['models'][kind]
            self.assertEqual(data['name'], self.manifest['kinds'][kind]['name'])
            self.assertFalse(data['present'] or data['packages'] or data['ready'])
            self.assertGreaterEqual(data['needed'], data['size'])
        self.assertEqual(state['models']['vision']['size'],
                         len(self.bodies['vision']) + len(self.bodies['mmproj']))

    def test_install_reports_progress_verifies_and_enables(self):
        code, events = self.run_cli('--install', 'vision')
        self.assertEqual(code, 0, events)
        progress = [e for e in events if 'done' in e]
        self.assertTrue(progress)
        self.assertTrue(all(isinstance(e['message'], str) and e['message'] for e in progress))
        self.assertEqual([e['done'] for e in progress], sorted(e['done'] for e in progress))
        self.assertTrue(all(e['done'] <= e['total'] for e in progress))
        self.assertEqual(progress[-1]['done'], progress[-1]['total'])
        state = events[-1]
        self.assertTrue(state['media'])
        self.assertTrue(state['models']['vision']['ready'])
        self.assertTrue(state['models']['text']['packages'])
        self.assertFalse(state['models']['speech']['packages'])
        self.assertEqual((self.runtime / 'llama' / 'ggml.dll').read_bytes(), b'l-ggml')
        self.assertEqual((self.runtime / 'media' / 'ffmpeg.exe').read_bytes(), b'ffmpeg')
        self.assertEqual((self.runtime / 'media' / 'yt-dlp.exe').read_bytes(), b'yt-dlp')
        self.assertEqual((self.runtime / 'models' / 'mmproj-Qwen3VL-2B-Instruct-Q8_0.gguf').read_bytes(),
                         self.bodies['mmproj'])
        self.assertFalse((self.runtime / 'llama' / 'llama-server.exe').exists())
        self.assertFalse((self.runtime / 'media' / 'ffplay.exe').exists())
        leftovers = [p.name for p in self.runtime.rglob('*') if p.suffix == '.part' or 'staging' in p.name]
        self.assertEqual(leftovers, [])
        self.assertEqual(sorted(p.name for p in (self.runtime / 'llama').iterdir()),
                         ['ggml.dll', 'llama-completion.exe', 'llama-mtmd-cli.exe'])

    def test_repair_missing_dll_and_truncated_cli(self):
        self.assertEqual(self.run_cli('--install', 'speech')[0], 0)
        for name in ('ggml.dll', 'whisper-cli.exe'):
            victim = self.runtime / 'whisper' / name
            if name.endswith('.dll'):
                victim.unlink()
            else:
                victim.write_bytes(b'')
            self.assertFalse(self.run_cli()[1][-1]['models']['speech']['ready'])
            self.assertEqual(self.run_cli('--install', 'speech')[0], 0)
            self.assertGreater(victim.stat().st_size, 0)

    def test_archive_entries_never_escape_the_runtime(self):
        code, events = self.run_cli('--install', 'speech')
        self.assertEqual(code, 0, events)
        self.assertFalse((self.base / 'escape.dll').exists())
        self.assertFalse((self.runtime.parent / 'escape.dll').exists())
        outside = [p for p in self.base.rglob('*') if p.is_file()
                   and self.runtime not in p.parents and p != self.manifest_path]
        self.assertEqual(outside, [])

    def test_checksum_mismatch_is_not_enabled(self):
        self.manifest['downloads']['text']['sha256'] = '0' * 64
        self.save()
        code, events = self.run_cli('--install', 'text')
        self.assertEqual(code, 1)
        self.assertIn('校验失败', events[-1]['error'])
        self.assertFalse((self.runtime / 'models' / 'Qwen3-1.7B-Q8_0.gguf').exists())
        self.assertEqual([p for p in self.runtime.rglob('*.part')], [])
        _, events = self.run_cli()
        self.assertFalse(events[-1]['models']['text']['ready'])

    def test_corrupt_archive_leaves_no_partial_tools(self):
        self.bodies['llama'] = b'not a zip'
        entry = self.manifest['downloads']['llama-cpp']
        entry.update(size=len(self.bodies['llama']), sha256=sha(self.bodies['llama']))
        self.save()
        self.network.files[entry['url']] = self.bodies['llama']
        code, events = self.run_cli('--install', 'text')
        self.assertEqual(code, 1)
        self.assertTrue(events[-1]['error'].endswith('。'))
        self.assertFalse((self.runtime / 'llama').exists() and any((self.runtime / 'llama').iterdir()))

    def test_interrupted_download_resumes_with_range(self):
        body = self.bodies['text']
        partial = self.runtime / 'downloads' / 'text.part'
        partial.parent.mkdir(parents=True)
        partial.write_bytes(body[:100])
        code, events = self.run_cli('--install', 'text')
        self.assertEqual(code, 0, events)
        url = self.manifest['downloads']['text']['url']
        self.assertIn((url, 'bytes=100-'), self.network.requests)
        self.assertEqual((self.runtime / 'models' / 'Qwen3-1.7B-Q8_0.gguf').read_bytes(), body)

    def test_speech_network_reset_resumes_only_unfinished_tool(self):
        url = self.manifest['downloads']['whisper-cpp']['url']
        open_request = self.network.open

        def reset_once(request, timeout):
            response = open_request(request, timeout)
            if request.full_url == url and not request.get_header('Range'):
                response.read = Mock(side_effect=[
                    self.bodies['whisper'][:71], ConnectionResetError('PRIVATE')])
            return response

        with patch.object(self.network, 'open', reset_once), patch('models.time.sleep'):
            code, events = self.run_cli('--install', 'speech')
        self.assertEqual(code, 0, events)
        self.assertTrue(events[-1]['models']['speech']['ready'])
        self.assertEqual([r for u, r in self.network.requests if u == url], [None, 'bytes=71-'])
        self.assertEqual(len(self.network.requests), 5)

    def test_model_timeout_preserves_partial_and_does_not_reinstall_tools(self):
        url = 'https://huggingface.co/example/model'
        self.manifest['downloads']['speech']['url'] = url
        self.save()
        self.network.files[url] = self.bodies['speech']
        open_request = self.network.open

        def stalled(request, timeout):
            response = open_request(request, timeout)
            if request.full_url == url:
                response.read = Mock(side_effect=[response.read(16), TimeoutError('PRIVATE')])
            return response

        with patch.object(self.network, 'open', stalled), patch('models.time.sleep'):
            code, events = self.run_cli('--install', 'speech')
        self.assertEqual(code, 1)
        self.assertRegex(events[-1]['error'], '模型文件.*Hugging Face.*超时')
        self.assertNotIn('PRIVATE', events[-1]['error'])
        self.assertEqual((self.runtime / 'downloads' / 'speech.part').read_bytes(), self.bodies['speech'][:48])
        self.assertTrue(models.windows_tools_ready('speech'))
        self.assertIsNone(models.windows_file('speech'))
        self.network.requests.clear()
        self.assertEqual(self.run_cli('--install', 'speech')[0], 0)
        self.assertEqual(self.network.requests, [(url, 'bytes=48-')])

    def test_unsupported_range_restarts_and_verifies_the_file(self):
        partial = self.runtime / 'downloads' / 'ffmpeg.part'
        partial.parent.mkdir(parents=True)
        partial.write_bytes(b'old prefix')
        open_request = self.network.open

        def no_range(request, timeout):
            if request.get_header('Range'):
                raise HTTPError(request.full_url, 416, 'Range Not Satisfiable', {}, None)
            return open_request(request, timeout)

        with patch.object(self.network, 'open', no_range), patch('models.time.sleep'):
            code, events = self.run_cli('--install', 'speech')
        self.assertEqual(code, 0, events)
        self.assertEqual((self.runtime / 'media' / 'ffmpeg.exe').read_bytes(), b'ffmpeg')

    def test_windows_failures_identify_the_component_without_leaking_details(self):
        for failure, expected, calls in (
            (URLError(TimeoutError('PRIVATE')), '超时', 3),
            (URLError(ssl.SSLCertVerificationError('PRIVATE')), '证书', 1),
            (HTTPError('https://PRIVATE', 403, 'PRIVATE', {}, None), 'HTTP 403', 1),
        ):
            with self.subTest(reason=expected), patch('models.time.sleep'), \
                    patch.object(self.network, 'open', side_effect=failure) as request:
                code, events = self.run_cli('--install', 'speech')
                self.assertEqual(code, 1)
                message = events[-1]['error']
                self.assertIn('ffmpeg', message)
                self.assertIn('GitHub', message)
                self.assertIn(expected, message)
                self.assertNotIn('PRIVATE', message)
                self.assertEqual(request.call_count, calls)

    def test_windows_tool_install_permission_error_is_not_a_network_failure(self):
        with patch('models.os.replace', side_effect=PermissionError('PRIVATE')):
            code, events = self.run_cli('--install', 'speech')
        self.assertEqual(code, 1)
        message = events[-1]['error']
        self.assertIn('ffmpeg', message)
        self.assertIn('权限', message)
        self.assertNotIn('PRIVATE', message)
        self.assertNotIn('网络', message)
        self.assertFalse(self.run_cli()[1][-1]['models']['speech']['ready'])

    def test_free_space_check_counts_only_missing_bytes_on_resume(self):
        partial = self.runtime / 'downloads' / 'speech.part'
        partial.parent.mkdir(parents=True)
        needed = models.windows_inventory()['models']['speech']['needed']
        partial.write_bytes(self.bodies['speech'][:100])
        with patch('models.shutil.disk_usage') as usage:
            usage.return_value.free = needed + 300_000_000 - 100
            code, events = self.run_cli('--install', 'speech')
        self.assertEqual(code, 0, events)
        self.assertTrue(events[-1]['models']['speech']['ready'])

    def test_phone_errors_explain_where_to_fix_missing_tools_or_model(self):
        def check_message(action, what):
            with self.assertRaises(ValueError) as error:
                action()
            message = str(error.exception)
            self.assertIn(what, message)
            self.assertIn('电脑', message)
            self.assertIn('设置 → 本地模型 → 语音转写', message)
            self.assertTrue(message.endswith('。') and len(message) < 100)

        check_message(lambda: windows_audio.executable('whisper-cli'), 'whisper-cli.exe')
        # Exercise the worker's real privacy/length filter on its way to the peer.
        with patch.object(sys, 'argv', ['process.py']), patch.object(sys, 'stdin') as incoming, \
                patch.object(sys, 'stdout') as outgoing, patch('process.resolve_share', return_value=''), \
                patch('process.engine.extract_metadata', return_value={}), patch('process.material.report'):
            incoming.buffer = io.BytesIO(b'{"url":"https://www.bilibili.com/video/BV1xx411c7mD"}')
            outgoing.buffer = io.BytesIO()
            process.main()
            reply = json.loads(outgoing.buffer.getvalue())
        self.assertEqual(reply['status'], 'retry')
        self.assertIn('设置 → 本地模型 → 语音转写', reply['message'])
        self.assertIn('whisper-cli.exe', reply['message'])
        self.assertNotIn(str(self.runtime), reply['message'])
        self.assertEqual(self.run_cli('--install', 'speech')[0], 0)
        dll = self.runtime / 'whisper' / 'ggml.dll'
        dll.unlink()
        check_message(windows_audio.model_file, '组件')
        self.assertEqual(self.run_cli('--install', 'speech')[0], 0)
        (self.runtime / 'models' / 'ggml-large-v3-turbo-q5_0.bin').unlink()
        check_message(windows_audio.model_file, '模型文件')

    def test_ready_kind_is_not_downloaded_again(self):
        self.assertEqual(self.run_cli('--install', 'speech')[0], 0)
        count = len(self.network.requests)
        code, events = self.run_cli('--install', 'speech')
        self.assertEqual(code, 0)
        self.assertEqual(len(self.network.requests), count)
        self.assertTrue(events[-1]['models']['speech']['ready'])

    def test_worker_finds_installed_runtime(self):
        self.assertEqual(self.run_cli('--install', 'speech')[0], 0)
        self.assertEqual(self.run_cli('--install', 'vision')[0], 0)
        material.enable_local_models(None)
        self.assertNotIn('INSPIRATION_TEXT_MODEL', os.environ)
        self.assertEqual(self.run_cli('--install', 'text')[0], 0)
        for path in self.runtime.rglob('*.exe'):
            path.chmod(0o700)
        self.assertEqual(windows_audio.executable('whisper-cli'),
                         str(self.runtime / 'whisper' / 'whisper-cli.exe'))
        self.assertEqual(windows_audio.executable('ffmpeg'), str(self.runtime / 'media' / 'ffmpeg.exe'))
        self.assertEqual(windows_audio.executable('yt-dlp'), str(self.runtime / 'media' / 'yt-dlp.exe'))
        self.assertEqual(windows_audio.model_file(),
                         self.runtime / 'models' / 'ggml-large-v3-turbo-q5_0.bin')
        material.enable_local_models(None)
        self.assertEqual(os.environ['INSPIRATION_TEXT_MODEL'],
                         str(self.runtime / 'models' / 'Qwen3-1.7B-Q8_0.gguf'))
        self.assertEqual(os.environ['INSPIRATION_VISION_MODEL'],
                         str(self.runtime / 'models' / 'Qwen3VL-2B-Instruct-Q4_K_M.gguf'))

    def test_default_runtime_is_under_local_app_data(self):
        with patch.dict(os.environ, {'LOCALAPPDATA': str(self.base / 'Local')}):
            del os.environ['INSPIRATION_RUNTIME']
            self.assertEqual(models.windows_runtime(),
                             self.base / 'Local' / 'InspirationInboxNext' / 'runtime')

    def test_unsupported_architecture_refuses_install(self):
        with patch('platform.machine', return_value='ARM64'):
            code, events = self.run_cli('--install', 'text')
        self.assertEqual(code, 1)
        self.assertIn('x64', events[-1]['error'])
        self.assertEqual(self.network.requests, [])


if __name__ == '__main__':
    unittest.main()
