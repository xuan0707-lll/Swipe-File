import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/browser_bridge.dart';

const _extension = 'oglckcjhdcmambhjfpljiicofhkhbkci';
const _origin = 'chrome-extension://$_extension';
const _pair = '/v1/pair';
const _capture = '/v1/capture';
const _link = 'https://www.bilibili.com/video/BV1xx411c7mD';
const _body = {
  'urls': [_link],
};

void main() {
  late Directory root;
  late BrowserBridge bridge;
  late HttpClient client;
  late List<List<String>> received;
  late int changes;

  Map<String, dynamic> submit(List<String> urls) {
    if (urls.first == 'fail') throw StateError('confidential error');
    received.add(urls);
    return {
      'results': [
        for (final _ in urls) {'status': 'added', 'message': '已加入待处理'},
      ],
    };
  }

  BrowserBridge makeBridge({int port = 0}) => BrowserBridge(
    root,
    submit,
    port: port,
    extensionId: _extension,
    onChanged: () => changes++,
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('browser-pair-test-');
    received = [];
    changes = 0;
    client = HttpClient()..findProxy = (_) => 'DIRECT';
    bridge = makeBridge();
  });

  tearDown(() async {
    client.close(force: true);
    await bridge.close();
    root.deleteSync(recursive: true);
  });

  Future<Map<String, dynamic>> send(
    String path,
    Object body, {
    String? token,
    int status = 200,
    String? origin = _origin,
    String? host,
    String method = 'POST',
    ContentType? type,
    bool chunked = false,
  }) async {
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${bridge.port}$path'),
    );
    if (origin != null) request.headers.set('origin', origin);
    if (host != null) request.headers.set('host', host);
    if (token != null) request.headers.set('authorization', 'Bearer $token');
    request.headers.contentType = type ?? ContentType.json;
    final bytes = utf8.encode(body is String ? body : jsonEncode(body));
    if (!chunked) request.contentLength = bytes.length;
    request.add(bytes);
    final reply = await request.close();
    final raw = await reply.transform(utf8.decoder).join();
    expect(reply.statusCode, status, reason: 'unexpected response to $path');
    expect(reply.headers.value('cache-control'), 'no-store');
    expect(reply.headers.value('access-control-allow-origin'), isNull);
    final data = jsonDecode(raw) as Map<String, dynamic>;
    if (status != 200) {
      expect(data.keys, ['error']);
      expect(data['error'], isNotEmpty);
      expect(raw, isNot(contains('confidential')));
    }
    return data;
  }

  Future<String> pair() async {
    final code = await bridge.issueCode();
    expect(code, matches(RegExp(r'^[a-zA-Z0-9_-]{24}$')));
    expect(bridge.pairing, isTrue);
    final reply = await send(_pair, {'code': code});
    expect(bridge.pairing, isFalse);
    expect(bridge.paired, isTrue);
    expect(reply['token'], isNotEmpty);
    return reply['token'] as String;
  }

  test('连接页只通过片段交接当前一次性码，读取页面不能配对或提交', () async {
    expect(() => bridge.connectUrl('bad'), throwsStateError);
    final oldCode = await bridge.issueCode();
    final code = await bridge.issueCode();
    expect(() => bridge.connectUrl(oldCode), throwsStateError);
    final url = bridge.connectUrl(code);
    expect(url.scheme, 'http');
    expect(url.host, '127.0.0.1');
    expect(url.port, bridge.port);
    expect(url.path, '/connect');
    expect(url.hasQuery, isFalse);
    expect(url.fragment == code, isTrue);
    Future<String> readPage() async {
      final request = await client.getUrl(url.removeFragment());
      request.headers.set('sec-fetch-site', 'none');
      request.headers.set('sec-fetch-dest', 'document');
      final response = await request.close();
      expect(response.statusCode, 200);
      final headers = response.headers;
      expect(headers.contentType?.mimeType, 'text/html');
      expect(headers.contentType?.charset, 'utf-8');
      expect(headers.value('cache-control'), 'no-store');
      expect(headers.value('x-content-type-options'), 'nosniff');
      expect(headers.value('x-frame-options'), 'DENY');
      expect(headers.value('referrer-policy'), 'no-referrer');
      expect(headers.value('access-control-allow-origin'), isNull);
      final csp = headers.value('content-security-policy')!;
      expect(csp, contains("default-src 'none'"));
      expect(csp, contains("frame-ancestors 'none'"));
      expect(csp, isNot(contains('unsafe-inline')));
      final nonce = RegExp("script-src 'nonce-([^']+)'").firstMatch(csp)![1]!;
      final page = await response.transform(utf8.decoder).join();
      expect(page.contains(code) || page.contains(oldCode), isFalse);
      expect(page, contains('<script nonce="$nonce">'));
      expect(page, contains('<style nonce="$nonce">'));
      expect(page, contains('location.hash.slice(1)'));
      expect(page, contains("history.replaceState(null, '', '/connect')"));
      expect(page, contains("chrome.runtime.sendMessage('$_extension'"));
      expect(page, contains("type: 'desktop-pair'"));
      expect(page, contains('reply?.ok === true'));
      expect(page, contains('chrome://extensions'));
      expect(page, isNot(contains('/v1/pair')));
      expect(page, isNot(contains('src=')));
      return nonce;
    }

    final nonce = await readPage();
    expect(await readPage(), isNot(nonce));
    expect(bridge.paired, isFalse);
    expect(bridge.pairing, isTrue);
    expect(root.listSync(), isEmpty);
    await send(_pair, {'code': code});
    expect(bridge.paired, isTrue);
    expect(() => bridge.connectUrl(code), throwsStateError);
    await send(_pair, {'code': code}, status: 403);
    expect(received, isEmpty);
  });

  test('连接页面拒绝跨来源、嵌入及异常地址，既有 API 仍要求扩展授权', () async {
    final url = bridge.connectUrl(await bridge.issueCode()).removeFragment();
    for (final entry in const {
      'host': 'example.org',
      'origin': 'https://www.bilibili.com',
      'sec-fetch-site': 'cross-site',
      'sec-fetch-dest': 'iframe',
    }.entries) {
      final request = await client.getUrl(url);
      request.headers.set(entry.key, entry.value);
      final response = await request.close();
      expect(response.statusCode, 403, reason: entry.key);
      expect(response.headers.contentType?.mimeType, 'application/json');
      await response.drain<void>();
    }
    for (final path in const [
      '/connect?code=bad',
      '/connect/',
      _pair,
      _capture,
    ]) {
      final request = await client.getUrl(url.resolve(path));
      final response = await request.close();
      expect(response.statusCode, 403, reason: path);
      await response.drain<void>();
    }
    await send('/connect', {}, status: 404);
    await send(_pair, {'code': ''}, status: 403);
    await send(_capture, _body, status: 401);
    expect(bridge.paired, isFalse);
    expect(received, isEmpty);
  });

  test('默认不监听，配对后重启恢复，撤销后重新打开不能使用旧凭据', () async {
    await bridge.restore();
    expect(bridge.running, isFalse);
    final token = await pair();
    expect(root.listSync(), hasLength(1));
    final saved = (root.listSync().single as File).readAsStringSync();
    expect(saved, isNot(contains(token)));
    await bridge.close();
    expect(bridge.running, isFalse);
    bridge = makeBridge();
    await bridge.restore();
    expect(bridge.running, isTrue);
    final response = await send(_capture, _body, token: token);
    expect(response['results'].single['status'], 'added');
    expect(received, [
      [_link],
    ]);
    await bridge.revoke();
    expect(bridge.running, isFalse);
    expect(bridge.paired, isFalse);
    expect(root.listSync(), isEmpty);
    await bridge.restore();
    expect(bridge.running, isFalse);
    await bridge.issueCode();
    await send(_capture, _body, token: token, status: 401);
    expect(received.length, 1);
    expect(changes, greaterThanOrEqualTo(4));
  });

  test('仅精确来源和本机地址能配对，拒绝网页、跨域探测、其他扩展和无凭据写入', () async {
    final code = {'code': await bridge.issueCode()};
    for (final origin in [
      null,
      'null',
      'https://example.org',
      '$_origin.evil',
      'chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    ]) {
      await send(_pair, code, origin: origin, status: 403);
    }
    await send(_pair, code, host: 'evil.example:${bridge.port}', status: 403);
    await send(_pair, code, method: 'OPTIONS', status: 405);
    await send(_pair, code, method: 'PUT', status: 405);
    await send('/v1/sync', code, status: 404);
    await send('$_pair?code=1', code, status: 404);
    await send(_pair, code, type: ContentType.text, status: 415);
    await send(_pair, code, chunked: true, status: 411);
    await send(_pair, {'code': 'a' * 513}, status: 413);
    await send(_capture, _body, status: 401);
    final token = (await send(_pair, code))['token'] as String;
    await send(_pair, code, status: 403);
    await send(
      _capture,
      _body,
      token: token,
      origin: 'https://www.bilibili.com',
      status: 403,
    );
    await send(_capture, _body, token: 'Z' * 44, status: 401);
    expect(received, isEmpty);
  });

  test('一次性配对码不能重放，重新生成作废旧码，配对成功后才替换原绑定', () async {
    final oldToken = await pair();
    final invalid = await bridge.issueCode();
    final code = await bridge.issueCode();
    await send(_pair, {'code': invalid}, status: 403);
    await send(_capture, _body, token: oldToken);
    final token = (await send(_pair, {'code': code}))['token'] as String;
    expect(token, isNot(oldToken));
    await send(_pair, {'code': code}, status: 403);
    await send(_capture, _body, token: oldToken, status: 401);
    await send(_capture, _body, token: token);
    expect(received.length, 2);
  });

  test('仅接受非空链接数组，限制数量及 UTF-8 字节，提交异常不泄漏内容', () async {
    final token = await pair();
    for (final data in <Object>[
      '{',
      'null',
      {},
      {'urls': []},
      {
        'urls': [2],
      },
      {
        'urls': [' '],
      },
      {..._body, 'other': 1},
      {'urls': 'not a list'},
    ]) {
      await send(_capture, data, token: token, status: 400);
    }
    await send(
      _capture,
      {'urls': List.filled(101, _link)},
      token: token,
      status: 413,
    );
    await send(
      _capture,
      {
        'urls': ['文' * 1366],
      },
      token: token,
      status: 413,
    );
    await send(
      _capture,
      {
        'urls': ['fail'],
      },
      token: token,
      status: 500,
    );
    expect(received, isEmpty);
    final valid = List.generate(100, (i) => '$_link?p=${i + 1}');
    final result = await send(_capture, {'urls': valid}, token: token);
    expect(result['results'], hasLength(100));
    expect(received.single, valid);
  });

  test('未配对时过期自动关闭，已有绑定不受新配对码过期影响', () async {
    const ttl = Duration(milliseconds: 50);
    await bridge.issueCode(ttl: ttl);
    await Future<void>.delayed(ttl * 4);
    expect(bridge.running, isFalse);
    expect(bridge.pairing, isFalse);
    final token = await pair();
    final code = await bridge.issueCode(ttl: ttl);
    await Future<void>.delayed(ttl * 4);
    expect(bridge.running, isTrue);
    expect(bridge.pairing, isFalse);
    await send(_pair, {'code': code}, status: 403);
    await send(_capture, _body, token: token);
  });

  test('另一个窗口曾占用端口并解除配对时，重试不能复活旧绑定', () async {
    await pair();
    final second = makeBridge(port: bridge.port);
    try {
      await expectLater(second.restore(), throwsA(isA<SocketException>()));
      expect(second.paired, isTrue);
      await bridge.revoke();
      await second.restore();
      expect(second.paired, isFalse);
      expect(second.running, isFalse);
    } finally {
      await second.close();
    }
  });

  test('绑定未能持久保存时不能显示成功或返回令牌，消除故障之后可以重试', () async {
    final code = {'code': await bridge.issueCode()};
    final blocker = Directory('${root.path}/browser-pair.sha256')..createSync();
    await send(_pair, code, status: 500);
    expect(bridge.paired, isFalse);
    expect(bridge.pairing, isTrue);
    expect(root.listSync(), hasLength(1));
    blocker.deleteSync();
    await send(_pair, code);
    expect(bridge.paired, isTrue);
  });

  test('端口占用可重试，配对、关闭与撤销并发不会遗留监听', () async {
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    bridge = makeBridge(port: other.port);
    try {
      await expectLater(bridge.issueCode(), throwsA(isA<SocketException>()));
      expect(bridge.running, isFalse);
      expect(bridge.pairing, isFalse);
    } finally {
      await other.close(force: true);
    }
    await pair();
    await bridge.close();
    await Future.wait([bridge.restore(), bridge.revoke(), bridge.restore()]);
    expect(bridge.paired, isFalse);
    expect(bridge.running, isFalse);
    await Future.wait([bridge.issueCode().then<void>((_) {}), bridge.close()]);
    expect(bridge.running, isFalse);
    expect(bridge.pairing, isFalse);
  });
}
