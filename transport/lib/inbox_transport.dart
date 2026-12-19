/// Small HTTPS transport. No sockets open until InboxServer.start or
/// InboxClient.pair/sync are called. No keys, credentials, or data are logged.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

export 'self_signed.dart' show writeSelfSignedCertificate;

typedef SyncHandler = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> payload,
);

const _timeout = Duration(seconds: 15);
const _maxBytes = 4 * 1024 * 1024;
final _random = Random.secure();
final _devicePattern = RegExp(r'^[0-9a-f]{32}$');
final _hashPattern = RegExp(r'^[0-9a-f]{64}$');

String _token() => List.generate(
      32,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();

String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

bool _same(String a, String b) {
  if (a.length != b.length) return false;
  var different = 0;
  for (var i = 0; i < a.length; ++i) {
    different |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return different == 0;
}

bool _local(InternetAddress address) {
  if (address.isLoopback) return true;
  final raw = address.rawAddress;
  if (raw.length == 16) return raw.first & 0xfe == 0xfc; // IPv6 ULA
  return raw[0] == 10 ||
      raw[0] == 172 && raw[1] >= 16 && raw[1] <= 31 ||
      raw[0] == 192 && raw[1] == 168;
}

/// Codes returned by a peer, or generated locally for protocol errors.
/// TLS, network and deadline failures are left as standard dart:io errors.
class InboxTransportException implements Exception {
  final int statusCode;
  const InboxTransportException(this.statusCode);

  @override
  String toString() => 'Inbox transport HTTP $statusCode';
}

Map<String, dynamic> _object(String input) {
  try {
    final value = jsonDecode(input);
    if (value is Map<String, dynamic>) return value;
  } on FormatException {
    // Do not propagate a parser message that quotes sensitive input.
  }
  throw const InboxTransportException(400);
}

Future<Map<String, dynamic>> _read(
  Stream<List<int>> body,
  int length,
  int limit,
) async {
  if (length < 0) throw const InboxTransportException(411);
  if (length > limit) throw const InboxTransportException(413);
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in body) {
    if (bytes.length + chunk.length > limit) {
      throw const InboxTransportException(413);
    }
    bytes.add(chunk);
  }
  if (bytes.length != length) throw const InboxTransportException(400);
  try {
    return _object(utf8.decode(bytes.takeBytes()));
  } on FormatException {
    throw const InboxTransportException(400);
  }
}

class InboxServer {
  final HttpServer _server;
  final SyncHandler _onSync;
  final void Function(Map<String, String>)? _onDevicesChanged;
  final Duration _deadline;
  final Map<String, String> _devices;
  final String fingerprint;
  String? _codeHash;
  final _elapsed = Stopwatch();
  Duration _expiry = Duration.zero;

  InboxServer._(
    this._server,
    this._onSync,
    this._onDevicesChanged,
    this._deadline,
    this._devices,
    this.fingerprint,
  );

  int get port => _server.port;
  InternetAddress get address => _server.address;

  /// For trusted storage by the host. Contains hashes only, never raw tokens.
  Map<String, String> get deviceHashes => Map.unmodifiable(_devices);

  /// Defaults to a random loopback port. A LAN host must explicitly choose
  /// a private interface. Never bind a wildcard or public interface.
  static Future<InboxServer> start({
    required File certificatePem,
    required File privateKeyPem,
    required SyncHandler onSync,
    void Function(Map<String, String>)? onDevicesChanged,
    InternetAddress? bindAddress,
    int port = 0,
    Duration timeout = _timeout,
    Map<String, String> deviceHashes = const {},
  }) async {
    final address = bindAddress ?? InternetAddress.loopbackIPv4;
    if (!_local(address) ||
        timeout <= Duration.zero ||
        deviceHashes.entries.any(
          (entry) =>
              !_devicePattern.hasMatch(entry.key) ||
              !_hashPattern.hasMatch(entry.value),
        )) {
      throw ArgumentError('Invalid LAN server settings');
    }
    final cert = await certificatePem.readAsBytes();
    final leaf = RegExp(
      r'-----BEGIN CERTIFICATE-----([^-]+)-----END CERTIFICATE-----',
    ).firstMatch(ascii.decode(cert))?.group(1);
    if (leaf == null) throw const FormatException('Expected a PEM certificate');
    final der = base64.decode(leaf.replaceAll(RegExp(r'\s'), ''));
    final context = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(cert)
      ..usePrivateKeyBytes(await privateKeyPem.readAsBytes());
    final http = await HttpServer.bindSecure(address, port, context);
    http.idleTimeout = timeout;
    final endpoint = InboxServer._(
      http,
      onSync,
      onDevicesChanged,
      timeout,
      Map.of(deviceHashes),
      sha256.convert(der).toString(),
    );
    http.listen(
      endpoint._serve,
      onError: (Object _) {
        // A failed connection does not terminate other clients.
      },
    );
    return endpoint;
  }

  /// Only the last QR remains usable. It expires even if wall time changes.
  String issuePairingCode({Duration ttl = const Duration(minutes: 2)}) {
    if (ttl <= Duration.zero || ttl > const Duration(minutes: 5)) {
      throw ArgumentError(
        'Pairing lifetime must be positive and at most 5 min',
      );
    }
    final secret = _token();
    _codeHash = _digest(secret);
    _expiry = ttl;
    _elapsed
      ..reset()
      ..start();
    return jsonEncode({
      'v': 1,
      'host': address.address,
      'port': port,
      'sha256': fingerprint,
      'code': secret,
    });
  }

  void cancelPairing() {
    _elapsed.stop();
    _codeHash = null;
  }

  bool revoke(String deviceId) {
    if (!_devices.containsKey(deviceId)) return false;
    _onDevicesChanged?.call(Map.of(_devices)..remove(deviceId));
    _devices.remove(deviceId);
    return true;
  }

  Future<void> close() async {
    cancelPairing();
    await _server.close(force: true);
  }

  Map<String, dynamic> _pair(Map<String, dynamic> body) {
    final candidate = body['code'];
    final expected = _codeHash;
    if (expected == null ||
        _elapsed.elapsed >= _expiry ||
        candidate is! String ||
        !_hashPattern.hasMatch(candidate) ||
        !_same(_digest(candidate), expected)) {
      throw const InboxTransportException(403);
    }
    // Single synchronous consume-and-issue section, even across parallel POSTs.
    cancelPairing();
    final id = _token().substring(0, 32);
    final key = _token();
    final hash = _digest(key);
    // Persist before acknowledging, even if the pairing dialog closes at once.
    _onDevicesChanged?.call({..._devices, id: hash});
    _devices[id] = hash;
    return {'id': id, 'key': key};
  }

  void _authorize(String? auth) {
    final bearer = RegExp(r'^Bearer ([0-9a-f]{32})\.([0-9a-f]{64})$')
        .firstMatch(auth ?? '');
    final digest = _devices[bearer?.group(1)];
    if (bearer == null ||
        digest == null ||
        !_same(digest, _digest(bearer.group(2)!))) {
      throw const InboxTransportException(401);
    }
  }

  Future<Map<String, dynamic>> _dispatch(HttpRequest request) async {
    final peer = request.connectionInfo?.remoteAddress;
    if (peer == null || !_local(peer)) throw const InboxTransportException(403);
    if (request.method != 'POST') throw const InboxTransportException(405);
    final path = request.uri.path;
    if (path != '/pair' && path != '/sync') {
      throw const InboxTransportException(404);
    }
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const InboxTransportException(415);
    }
    final pairing = path == '/pair';
    final auth = request.headers.value(HttpHeaders.authorizationHeader);
    if (!pairing) _authorize(auth);
    final body = await _read(
      request,
      request.contentLength,
      pairing ? 512 : _maxBytes,
    ).timeout(_deadline);
    if (pairing) return _pair(body);
    _authorize(auth); // Credential might have been revoked during the upload.
    final response = await _onSync(body).timeout(_deadline);
    _authorize(auth);
    return response;
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    response.persistentConnection = false;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    var status = 200;
    var bytes = const <int>[];
    try {
      bytes = utf8.encode(jsonEncode(await _dispatch(request)));
      if (bytes.length > _maxBytes) status = 413;
    } on InboxTransportException catch (error) {
      status = error.statusCode;
    } on TimeoutException {
      status = 408;
    } catch (_) {
      status = 500;
    }
    if (status != 200) bytes = utf8.encode('{"error":$status}');
    try {
      response.statusCode = status;
      response.contentLength = bytes.length;
      response.add(bytes);
      await response.close().timeout(_deadline);
    } catch (_) {
      // The client may have disconnected before the response completed.
    }
  }
}

class InboxClient {
  final InternetAddress _address;
  final int _port;
  final String _fingerprint;

  /// Public certificate pin for Bonjour routing. No credential export required.
  String get fingerprint => _fingerprint;

  final String deviceId;
  final String _key;
  final Duration _deadline;

  InboxClient._(
    this._address,
    this._port,
    this._fingerprint,
    this.deviceId,
    this._key,
    this._deadline,
  );

  static InboxClient _parse(
    String input,
    Duration timeout, {
    required bool pairing,
  }) {
    if (input.length > 1024) throw const InboxTransportException(400);
    final data = _object(input);
    final host = data['host'];
    final address = host is String ? InternetAddress.tryParse(host) : null;
    final port = data['port'];
    final hash = data['sha256'];
    final id = pairing ? '' : data['id'];
    final key = data[pairing ? 'code' : 'key'];
    if (data['v'] != 1 ||
        address == null ||
        !_local(address) ||
        port is! int ||
        port < 1 ||
        port > 65535 ||
        hash is! String ||
        !_hashPattern.hasMatch(hash) ||
        id is! String ||
        (!pairing && !_devicePattern.hasMatch(id)) ||
        key is! String ||
        !_hashPattern.hasMatch(key) ||
        timeout <= Duration.zero) {
      throw const InboxTransportException(400);
    }
    return InboxClient._(address, port, hash, id, key, timeout);
  }

  static Future<InboxClient> pair(
    String qr, {
    Duration timeout = _timeout,
  }) async {
    final client = _parse(qr, timeout, pairing: true);
    final result = await client._post('/pair', {'code': client._key});
    return restore(
      jsonEncode({
        'v': 1,
        'host': client._address.address,
        'port': client._port,
        'sha256': client._fingerprint,
        'id': result['id'],
        'key': result['key'],
      }),
      timeout: timeout,
    );
  }

  /// Contains a bearer token. Save only in platform secure storage.
  String exportCredential() => jsonEncode({
        'v': 1,
        'host': _address.address,
        'port': _port,
        'sha256': _fingerprint,
        'id': deviceId,
        'key': _key,
      });

  static InboxClient restore(
    String credential, {
    Duration timeout = _timeout,
  }) =>
      _parse(credential, timeout, pairing: false);

  /// After Bonjour discovery, update the network endpoint but **never** the pin.
  InboxClient at(InternetAddress address, int port) {
    if (!_local(address) || port < 1 || port > 65535) {
      throw ArgumentError('Invalid LAN address');
    }
    return InboxClient._(
      address,
      port,
      _fingerprint,
      deviceId,
      _key,
      _deadline,
    );
  }

  Future<Map<String, dynamic>> sync(Map<String, dynamic> payload) =>
      _post('/sync', payload);

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> payload,
  ) async {
    final body = utf8.encode(jsonEncode(payload));
    if (body.length > _maxBytes) throw const InboxTransportException(413);
    // No shared connection pool, system trust bypass, proxies or redirects.
    var verified = false;
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = _deadline
      ..findProxy = ((_) => 'DIRECT')
      ..autoUncompress = false
      ..badCertificateCallback = (cert, host, port) {
        final now = DateTime.now();
        return verified = port == _port &&
            !now.isBefore(cert.startValidity) &&
            now.isBefore(cert.endValidity) &&
            _same(sha256.convert(cert.der).toString(), _fingerprint);
      };
    try {
      final uri = Uri(
        scheme: 'https',
        host: _address.address,
        port: _port,
        path: path,
      );
      final request = await client.postUrl(uri).timeout(_deadline);
      // Fail closed if a platform trusts the peer without calling the verifier.
      if (!verified) {
        request.abort();
        throw const HandshakeException('Missing peer verification');
      }
      request.followRedirects = false;
      request.persistentConnection = false;
      request.headers.contentType = ContentType.json;
      if (path == '/sync') {
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer $deviceId.$_key',
        );
      }
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close().timeout(_deadline);
      if (response.statusCode != 200) {
        throw InboxTransportException(response.statusCode);
      }
      return await _read(
        response,
        response.contentLength,
        _maxBytes,
      ).timeout(_deadline);
    } finally {
      client.close(force: true);
    }
  }
}
