import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:inbox_transport/inbox_transport.dart';

void check(bool value, String label) {
  if (!value) throw StateError('Failed: $label');
  print('PASS $label');
}

Future<bool> rejected(Future<Object?> f, int code) async {
  try {
    await f;
    return false;
  } on InboxTransportException catch (e) {
    return e.statusCode == code;
  }
}

Future<int> testRequest(InboxServer server, String path, String text) async {
  final http = HttpClient(context: SecurityContext(withTrustedRoots: false))
    ..badCertificateCallback = (cert, _, __) =>
        sha256.convert(cert.der).toString() == server.fingerprint;
  try {
    final uri = Uri(
        scheme: 'https',
        host: server.address.address,
        port: server.port,
        path: path);
    final request = await http.postUrl(uri);
    final bytes = utf8.encode(text);
    request.headers.contentType = ContentType.json;
    request.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    http.close(force: true);
  }
}

Future<void> main() async {
  // Windows has no OpenSSL: the app's pure-Dart certificate must pass the
  // same suite. On machines with OpenSSL, also check the original path.
  if (!Platform.isWindows) await suite(dart: false);
  await suite(dart: true);
}

Future<void> suite({required bool dart}) async {
  print('-- ${dart ? 'Dart' : 'OpenSSL'} certificate');
  final dir = await Directory.systemTemp.createTemp('inbox-https-');
  final key = File('${dir.path}/temp.key');
  final cert = File('${dir.path}/temp.pem');
  var count = 0;
  Future<Map<String, dynamic>> echo(Map<String, dynamic> data) async {
    count++;
    if (data['fail'] == true) throw StateError('not for the client');
    if (data['wait'] == true) {
      await Future.delayed(const Duration(milliseconds: 750));
    }
    return {'result': data};
  }

  Map<String, String> saved = {};
  Future<InboxServer> start({Map<String, String> devices = const {}}) =>
      InboxServer.start(
          certificatePem: cert,
          privateKeyPem: key,
          onSync: echo,
          onDevicesChanged: (hashes) => saved = hashes,
          timeout: const Duration(milliseconds: 500),
          deviceHashes: devices);

  InboxServer? active;
  try {
    if (dart) {
      await writeSelfSignedCertificate(certificate: cert, privateKey: key);
      check(
          cert.readAsStringSync().startsWith('-----BEGIN CERTIFICATE-----') &&
              key.readAsStringSync().startsWith('-----BEGIN PRIVATE KEY-----'),
          'Dart writes PEM certificate and PKCS#8 key');
      if (!Platform.isWindows) {
        // iPhone pins the leaf and evaluates it as its own anchor.
        final verify = await Process.run('openssl',
            ['verify', '-x509_strict', '-CAfile', cert.path, cert.path]);
        check(verify.exitCode == 0, 'Dart certificate verifies as its own root');
        final text = await Process.run(
            'openssl', ['x509', '-noout', '-subject', '-checkend', '86400', '-in', cert.path]);
        check(text.exitCode == 0 && '${text.stdout}'.contains('InspirationInbox'),
            'Dart certificate names InspirationInbox and is currently valid');
      }
      if (Platform.isMacOS) {
        // Same policy iOS PendingSync applies: basic X.509, leaf as only anchor.
        final apple = await Process.run('/usr/bin/security', [
          'verify-cert', '-c', cert.path, '-r', cert.path, '-p', 'basic', '-L', '-q'
        ]);
        check(apple.exitCode == 0, 'Apple basic X.509 policy accepts Dart certificate');
      }
    }
    final generate = dart
        ? ProcessResult(0, 0, '', '')
        : await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-subj',
      '/CN=localhost',
      '-keyout',
      key.path,
      '-out',
      cert.path,
    ]);
    if (generate.exitCode != 0) {
      throw StateError('OpenSSL did not create TLS test assets');
    }
    final server = active = await start();
    check(server.address.isLoopback, 'loopback only');
    check(await testRequest(server, '/pair', '[]') == 400,
        'refuse non-object payload');
    check(await testRequest(server, '/pair', 'x' * 513) == 413,
        'server limits pairing body');
    check(await testRequest(server, '/sync', '{}') == 401 && count == 0,
        'deny requests without authorization');
    check(
        await testRequest(server, '/unknown', '{}') == 404, 'limit endpoints');
    final cancelled = server.issuePairingCode();
    server.cancelPairing();
    check(await rejected(InboxClient.pair(cancelled), 403), 'cancel QR early');
    final expired =
        server.issuePairingCode(ttl: const Duration(milliseconds: 1));
    await Future.delayed(const Duration(milliseconds: 5));
    check(await rejected(InboxClient.pair(expired), 403), 'expired QR');
    final old = server.issuePairingCode();
    final qr = server.issuePairingCode();
    check(await rejected(InboxClient.pair(old), 403), 'superseded QR');
    final other = jsonDecode(qr) as Map;
    other['sha256'] = 'a' * 64;
    var failedHandshake = false;
    try {
      await InboxClient.pair(jsonEncode(other));
    } on HandshakeException {
      failedHandshake = true;
    }
    check(failedHandshake, 'refuse wrong TLS pin');
    other['host'] = '0.0.0.0';
    check(await rejected(InboxClient.pair(jsonEncode(other)), 400),
        'refuse wildcard address');
    final client = await InboxClient.pair(qr);
    check(
        saved[client.deviceId] == server.deviceHashes[client.deviceId] &&
            saved.isNotEmpty,
        'pair persisted before reply');
    check(await rejected(InboxClient.pair(qr), 403), 'one use only');
    final json = {'url': 'https://b23.tv/example', 'note': '一段批注 📝'};
    final reply = await client.sync(json);
    check(
        client.fingerprint == server.fingerprint &&
            reply['result']['note'] == json['note'] &&
            count == 1,
        'UTF-8 HTTPS exchange');
    final restored = InboxClient.restore(client.exportCredential());
    final forged = jsonDecode(client.exportCredential()) as Map;
    forged['key'] = 'a' * 64;
    check(
        await rejected(
                InboxClient.restore(jsonEncode(forged)).sync(json), 401) &&
            count == 1,
        'wrong token cannot reach handler');
    check(await rejected(client.sync({'text': 'A' * (4 * 1024 * 1024)}), 413),
        'oversized body');
    check(await rejected(client.sync({'fail': true}), 500),
        'handler failures stay private');
    check(await rejected(client.sync({'wait': true}), 408), 'sync deadline');
    final hashes = server.deviceHashes;
    await server.close();
    final second = active = await start(devices: hashes);
    final moved = restored.at(second.address, second.port);
    check((await moved.sync(json))['result']['url'] == json['url'],
        'restore from hashes on a different port');
    check(
        second.revoke(client.deviceId) && await rejected(moved.sync(json), 401),
        'device revocation');
    check(saved.isEmpty, 'device removed in persisted state');
    final race = second.issuePairingCode();
    final paired = await Future.wait([
      rejected(InboxClient.pair(race), 403),
      rejected(InboxClient.pair(race), 403)
    ]);
    check(paired[0] != paired[1] && second.deviceHashes.length == 1,
        'single winner of simultaneous pairing');
  } finally {
    await active?.close();
    await dir.delete(recursive: true);
  }
}
