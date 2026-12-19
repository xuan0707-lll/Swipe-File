import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Local, write-only bridge. The browser never receives phone credentials or
/// access to the library. Each library stores only a hash of its own token.
class BrowserBridge {
  BrowserBridge(
    Directory root,
    this._submit, {
    required String extensionId,
    int port = 19868,
    this.onChanged,
  }) : _origin = 'chrome-extension://$extensionId',
       _port = port,
       _binding = File(p.join(root.path, 'browser-pair.sha256')) {
    if (!RegExp(r'^[a-p]{32}$').hasMatch(extensionId)) {
      throw ArgumentError('浏览器扩展标识无效。');
    }
  }

  final Map<String, dynamic> Function(List<String>) _submit;
  final void Function()? onChanged;
  final String _origin;
  final int _port;
  final File _binding;
  static const _deadline = Duration(seconds: 5);
  static const _lifetime = Duration(minutes: 2);
  final _random = Random.secure();
  HttpServer? _server;
  String? _tokenHash, _codeHash;
  Timer? _timer;
  DateTime? _expires;
  Future<void> _idle = Future.value();

  int get port => _server?.port ?? _port;
  bool get paired => _tokenHash != null;
  bool get running => _server != null;
  bool get pairing => _codeHash != null && DateTime.now().isBefore(_expires!);

  /// Only the desktop's explicit connect action obtains this short-lived URL.
  /// The fragment never travels in the HTTP request or the page's response.
  Uri connectUrl(String code) {
    if (!running || !_validCode(code)) throw StateError('请先生成有效的浏览器连接码。');
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: '/connect',
      fragment: code,
    );
  }

  bool _validCode(Object? value) =>
      value is String &&
      value.length == 24 &&
      pairing &&
      _hash(value) == _codeHash;

  String _secret(int bytes) =>
      base64Url.encode(List.generate(bytes, (_) => _random.nextInt(256)));
  String _hash(String secret) =>
      sha256.convert(utf8.encode('$_origin\n$secret')).toString();

  // A pending socket bind must never finish after a later close or revoke.
  Future<T> _change<T>(Future<T> Function() action) {
    final operation = _idle.then((_) => action());
    _idle = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  void _loadBinding() {
    // Another instance may revoke or replace the token while this instance
    // is waiting for the port. Never retry with a cached credential.
    if (running) return;
    _tokenHash = null;
    if (FileSystemEntity.typeSync(_binding.path, followLinks: false) !=
            FileSystemEntityType.file ||
        _binding.lengthSync() != _origin.length + 65) {
      return;
    }
    final saved = _binding.readAsStringSync(encoding: latin1).split('\n');
    if (saved.length == 2 &&
        saved.first == _origin &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(saved.last)) {
      _tokenHash = saved.last;
    }
  }

  Future<void> _listen() async {
    if (running) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
    _server = server;
    server.idleTimeout = _deadline;
    server.listen(
      (request) => _serve(server, request),
      onError: (Object _) {}, // A disconnected client cannot stop the listener.
    );
  }

  Future<void> restore() => _change(() async {
    if (running) return;
    final previous = paired;
    try {
      _loadBinding();
      if (paired) await _listen();
    } finally {
      if (previous || paired) onChanged?.call();
    }
  });

  Future<String> issueCode({Duration ttl = _lifetime}) => _change(() async {
    if (ttl <= Duration.zero || ttl > _lifetime) {
      throw ArgumentError('配对码的有效期不得超过两分钟。');
    }
    try {
      _loadBinding();
      await _listen();
      _cancelCode();
      final code = _secret(18);
      final digest = _hash(code);
      _codeHash = digest;
      _expires = DateTime.now().add(ttl);
      _timer = Timer(ttl, () {
        unawaited(
          _change(() async {
            if (_codeHash != digest) return;
            _cancelCode();
            if (!paired) await _stop();
            onChanged?.call();
          }),
        );
      });
      return code;
    } finally {
      onChanged?.call();
    }
  });

  void _cancelCode() {
    _timer?.cancel();
    _timer = null;
    _codeHash = null;
    _expires = null;
  }

  Future<void> _stop() async {
    _cancelCode();
    final current = _server;
    _server = null;
    await current?.close(force: true);
  }

  Future<void> close() => _change(_stop);

  Future<void> revoke() => _change(() async {
    try {
      await _stop();
      if (_binding.existsSync()) _binding.deleteSync();
      _tokenHash = null;
    } finally {
      onChanged?.call();
    }
  });

  // No suspension between matching a one-time code and replacing the binding.
  // On a storage error the previous binding still works and no token is sent.
  Map<String, dynamic> _pair(Object? code) {
    if (!_validCode(code)) {
      throw const _Reject(403, '连接码无效或已过期，请重新生成。');
    }
    final token = _secret(33);
    final digest = _hash(token);
    final temp = File('${_binding.path}.${_secret(12)}.new');
    temp.createSync(exclusive: true);
    try {
      temp.writeAsStringSync('$_origin\n$digest', flush: true);
      temp.renameSync(_binding.path);
    } finally {
      if (temp.existsSync()) temp.deleteSync();
    }
    _tokenHash = digest;
    _cancelCode();
    onChanged?.call();
    return {'token': token};
  }

  void _authorize(String? header) {
    if (header == null ||
        !header.startsWith('Bearer ') ||
        _hash(header.substring('Bearer '.length)) != _tokenHash) {
      throw const _Reject(401, '扩展尚未连接，请重新配对。');
    }
  }

  Future<Map<String, dynamic>> _read(HttpRequest request, int limit) async {
    final length = request.contentLength;
    if (length < 0) throw const _Reject(411, '请求缺少内容长度。');
    if (length > limit) throw const _Reject(413, '提交的内容过长。');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request) {
      if (bytes.length + chunk.length > limit) {
        throw const _Reject(413, '提交的内容过长。');
      }
      bytes.add(chunk);
    }
    if (bytes.length != length) throw const FormatException();
    final value = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (value is! Map<String, dynamic> || value.length != 1) {
      throw const FormatException();
    }
    return value;
  }

  Future<Map<String, dynamic>> _dispatch(
    HttpServer server,
    HttpRequest request,
  ) async {
    final headers = request.headers;
    if (headers.value('origin') != _origin) {
      throw const _Reject(403, '请使用已授权的浏览器扩展。');
    }
    if (request.method != 'POST') throw const _Reject(405, '请求方式无效。');
    final path = request.uri.toString();
    final pair = path == '/v1/pair';
    if (!pair && path != '/v1/capture') throw const _Reject(404, '接口不存在。');
    if (headers.contentType?.mimeType != 'application/json') {
      throw const _Reject(415, '只接受 JSON。');
    }
    final auth = headers.value('authorization');
    if (!pair) _authorize(auth);
    final body = await _read(
      request,
      pair ? 512 : 512 * 1024,
    ).timeout(_deadline);
    if (_server != server) throw const _Reject(401, '连接已关闭。');
    if (pair) return _pair(body['code']);
    _authorize(auth); // The user may have replaced the token during the upload.
    final urls = body['urls'];
    if (urls is! List || urls.isEmpty) throw const FormatException();
    if (urls.length > 100) throw const _Reject(413, '每批最多提交 100 条作品。');
    for (final url in urls) {
      if (url is! String || url.trim().isEmpty) throw const FormatException();
      if (utf8.encode(url).length > 4096) throw const _Reject(413, '作品链接过长。');
    }
    return _submit(urls.cast<String>());
  }

  List<int> _connectPage(HttpRequest request) {
    final headers = request.headers;
    final site = headers.value('sec-fetch-site');
    final dest = headers.value('sec-fetch-dest');
    if (headers.value('origin') != null ||
        (site != null && site != 'none' && site != 'same-origin') ||
        (dest != null && dest != 'document')) {
      throw const _Reject(403, '请从灵感库电脑端打开连接页面。');
    }
    final nonce = _secret(24);
    request.response.headers
      ..contentType = ContentType.html
      ..set('x-content-type-options', 'nosniff')
      ..set('x-frame-options', 'DENY')
      ..set('referrer-policy', 'no-referrer')
      ..set('cross-origin-opener-policy', 'same-origin')
      ..set('cross-origin-resource-policy', 'same-origin')
      ..set(
        'content-security-policy',
        "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; "
            "form-action 'none'; style-src 'nonce-$nonce'; script-src 'nonce-$nonce'",
      );
    final extensionId = Uri.parse(_origin).host;
    return utf8.encode(_connectionHtml(nonce, extensionId));
  }

  Future<void> _serve(HttpServer server, HttpRequest request) async {
    final response = request.response;
    response.persistentConnection = false;
    response.headers.contentType = ContentType.json;
    response.headers.set('cache-control', 'no-store');
    var status = 200;
    String? error;
    List<int> bytes = [];
    try {
      if (_server != server ||
          request.connectionInfo?.remoteAddress.isLoopback != true ||
          request.headers.value('host') != '127.0.0.1:${server.port}') {
        throw const _Reject(403, '请从这台电脑连接。');
      }
      if (request.method == 'GET' && request.uri.toString() == '/connect') {
        bytes = _connectPage(request);
      } else {
        bytes = utf8.encode(jsonEncode(await _dispatch(server, request)));
      }
    } on _Reject catch (e) {
      status = e.status;
      error = e.message;
    } on TimeoutException {
      status = 408;
      error = '接收超时。';
    } on FormatException {
      status = 400;
      error = '请求内容无效。';
    } on HttpException {
      status = 400;
      error = '请求格式无效。';
    } catch (_) {
      status = 500;
      error = '未能确认写入，请稍后重试。';
    }
    if (error != null) bytes = utf8.encode(jsonEncode({'error': error}));
    try {
      response.statusCode = status;
      response.contentLength = bytes.length;
      response.add(bytes);
      await response.close().timeout(_deadline);
    } catch (_) {
      // The client may already have disconnected.
    }
  }
}

class _Reject implements Exception {
  final int status;
  final String message;
  const _Reject(this.status, this.message);
}

// The HTML is identical for every pairing attempt except for the CSP nonce.
// Only the extension contacts /v1/pair and receives the permanent credential.
String _connectionHtml(String nonce, String extensionId) =>
    '''
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>灵感库 · 连接浏览器</title>
<script nonce="$nonce">
(() => {
  'use strict';
  const code = location.hash.slice(1);
  history.replaceState(null, '', '/connect');
  document.addEventListener('DOMContentLoaded', () => {
    const title = document.getElementById('title');
    const note = document.getElementById('note');
    let settled = false;
    let timer;
    function finish(ok, message) {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      title.textContent = ok ? '浏览器已连接' : '还没有连上浏览器';
      note.textContent = message;
      document.getElementById(ok ? 'ready' : 'help').hidden = false;
    }
    if (!/^[a-zA-Z0-9_-]{24}\$/.test(code)) {
      finish(false, '这个页面没有有效的连接码，请回到电脑端重新连接。');
      return;
    }
    const missing = '当前浏览器没有找到可用的灵感库扩展，请先在 Chrome 里安装或启用扩展。';
    if (!window.chrome?.runtime?.sendMessage) {
      finish(false, missing);
      return;
    }
    timer = setTimeout(() => {
      finish(false, '还没收到扩展确认，请先在电脑端查看连接状态。');
    }, 17000);
    try {
      chrome.runtime.sendMessage('$extensionId', {type: 'desktop-pair', code}, reply => {
        if (chrome.runtime.lastError) {
          finish(false, missing);
        } else if (reply?.ok === true) {
          finish(true, '可以关闭这个页面了。收藏时请保持灵感库电脑端运行。');
        } else {
          finish(false, '连接码可能已过期。请保持电脑端运行，再从电脑端重新连接。');
        }
      });
    } catch {
      finish(false, missing);
    }
  }, {once: true});
})();
</script>
<style nonce="$nonce">
* { box-sizing: border-box }
body { margin: 0; min-height: 100vh; display: grid; place-items: center;
  background: #f2f6fd; color: #1c2d46; font: 16px/1.75 system-ui, sans-serif }
main { width: min(560px, 92vw); margin: 28px auto; padding: clamp(22px, 5vw, 42px);
  background: white; border: 1px solid #dee7f4; border-radius: 22px; box-shadow: 0 16px 44px #18375c0c }
header { display: flex; align-items: center; gap: 10px; font-weight: 600; color: #195aba }
svg { width: 34px; height: 34px }
h1 { margin: 22px 0 8px; font-size: 28px; line-height: 1.35 }
p { margin: 0; color: #475b76 }
section { border-top: 1px solid #e4eaf3; margin-top: 22px; padding-top: 20px }
section p + p { margin-top: 12px }
strong { color: #152942 }
kbd, code { background: #edf4ff; color: #164f9e; padding: 2px 6px; border-radius: 5px;
  white-space: nowrap; font: 500 14px/1.6 system-ui, sans-serif }
</style>
</head>
<body>
<main>
<header>
  <svg viewBox="0 0 34 34" aria-hidden="true">
    <rect width="34" height="34" rx="9" fill="#f0f3f8"/>
    <path d="M7 10v14m4-11v8m4-6v4" stroke="#ef4233" stroke-width="2.6" stroke-linecap="round"/>
    <path d="M20 12h8m-8 5h8m-8 5h5" stroke="#202a3a" stroke-width="2.6" stroke-linecap="round"/>
  </svg>
  灵感库
</header>
<div role="status">
  <h1 id="title">正在连接浏览器…</h1>
  <p id="note">请稍候，正在等待扩展确认。</p>
</div>
<section id="ready" hidden>
  <p><strong>收藏当前作品</strong>　打开抖音、小红书或 B 站的作品页，按默认快捷键 <kbd>Ctrl + Shift + Y</kbd> 即可加入转写队列。</p>
  <p><strong>导入以前的收藏</strong>　打开网站的收藏夹，点工具栏里的灵感库扩展，选好作品并确认后才会开始转写。</p>
</section>
<section id="help" hidden>
  <p>在电脑端的“设置 → 浏览器扩展”里打开扩展文件夹。然后在 Chrome 地址栏输入 <code>chrome://extensions</code>，打开“开发者模式”。</p>
  <p>点“加载未打包的扩展程序”，选择“灵感库网页扩展”文件夹。也可以把整个文件夹拖进扩展管理页。</p>
  <p>安装后回到电脑端重新连接。如果你使用其他浏览器，也可以在扩展里粘贴电脑端生成的连接码。</p>
</section>
<noscript>请在浏览器中启用 JavaScript 后，回到电脑端重新连接。</noscript>
</main>
</body>
</html>
''';
