import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'iphone_install.dart';

/// An anonymous /v3/client_info check. Only the signer uses the saved session.
class SigningServiceRoute {
  final Future<int> Function(Uri) _probe;
  const SigningServiceRoute({Future<int> Function(Uri) probe = _getClientInfo})
    : _probe = probe;

  // Keep these in sync with Sidelight routes.rs and omnisette/src/lib.rs.
  static const _primary = 'mac-ani.jkcoxson.com';
  static const _servers = {
    'https://$_primary',
    'https://ani.sidestore.zip',
    'https://ani.stikstore.app',
    'https://ani.npeg.us',
    'https://ani.iloader.app',
  };
  static const _mac = 'MacBookPro17-1-Mac-OS-X-27-2-1-26B131';
  static const _identity = {
    'client_info':
        '<MacBookPro17,1> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>',
    'user_agent': 'akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0',
  };
  static const _timeout = Duration(seconds: 12);
  static const _busy = InstallIssue('签名正在进行，请稍后再试。', retry: true);
  static const _unsafe = InstallIssue('签名配置无效或已发生变化，已停止操作。');
  static const _unavailable = InstallIssue(
    '登录时使用的验证服务暂不可用，已保留登录资料。',
    retry: true,
    canRevalidate: true,
  );
  static final _running = <String>{};

  static Future<int> _getClientInfo(Uri url) async {
    final client = HttpClient()
      ..userAgent = null
      ..connectionTimeout = _timeout;
    try {
      return await _request(client, url).timeout(_timeout);
    } finally {
      client.close(force: true);
    }
  }

  static Future<int> _request(HttpClient client, Uri url) async {
    final request = await client.getUrl(url);
    request.followRedirects = false;
    final response = await request.close();
    if (response.statusCode != 200) return response.statusCode;
    // A proxy may return an HTML error page with HTTP 200. Only accept the
    // two strings expected by Sidelight. Neither is used as our identity.
    final data = <int>[];
    await for (final part in response) {
      if (data.length + part.length > 16384) return 502;
      data.addAll(part);
    }
    final info = jsonDecode(utf8.decode(data));
    return info is Map &&
            info['client_info'] is String &&
            info['user_agent'] is String
        ? 200
        : 502;
  }

  Future<void> _check(String host) async {
    final int status;
    try {
      status = await _probe(
        Uri.https(host, '/v3/client_info'),
      ).timeout(_timeout);
    } catch (_) {
      throw _unavailable;
    }
    if (status == 200) return;
    if (status >= 400 &&
        status < 500 &&
        !const {408, 425, 429}.contains(status)) {
      throw const InstallIssue('签名验证服务拒绝了请求，已停止自动尝试。');
    }
    throw _unavailable;
  }

  static FileSystemEntityType _type(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false);

  static bool _builtInIdentity(Object? value) =>
      value is Map &&
      value.length == _identity.length &&
      _identity.entries.every((e) => value[e.key] == e.value);

  // Sidelight remembers the route after a successful sign-in. A missing file
  // selects the original server. Each other server has a distinct machine
  // identity, even when its Mac model and OS strings match the original.
  static String _activeHost(Directory home) {
    final file = File(p.join(home.path, 'sign-in-routes.json'));
    final type = _type(file.path);
    if (type == FileSystemEntityType.notFound) return _primary;
    if (type != FileSystemEntityType.file || file.lengthSync() > 16384) {
      throw _unsafe;
    }

    // Serde rejects duplicate fields and would silently use the default route.
    // Require the same unambiguous document on both sides of the boundary.
    var members = 0;
    final config = jsonDecode(
      file.readAsStringSync(),
      reviver: (key, value) {
        if (key is String) members++;
        if (value is Map) members -= value.length;
        return value;
      },
    );
    if (members != 0 ||
        config is! Map ||
        config.length != 3 ||
        !config.containsKey('active'))
      throw _unsafe;
    final servers = config['servers'];
    final identities = config['identities'];
    final active = config['active'];
    if (servers is! List ||
        servers.isEmpty ||
        !servers.every(_servers.contains) ||
        servers.toSet().length != servers.length ||
        identities is! List ||
        identities.length != 1 ||
        !_builtInIdentity(identities.first))
      throw _unsafe;
    if (active == null && servers.first == 'https://$_primary') return _primary;
    if (active is! Map ||
        active.length != 2 ||
        !servers.contains(active['server']) ||
        !_builtInIdentity(active['identity']))
      throw _unsafe;
    return Uri.parse(active['server'] as String).host;
  }

  // Missing or malformed state makes the native provider create a new identity.
  // Keep a local digest only long enough to detect changes during the probe.
  static (String, Digest) _savedRoute(Directory home) {
    try {
      if (_type(home.path) != FileSystemEntityType.directory) throw _unsafe;
      final host = _activeHost(home);
      var dir = home.path;
      if (host != _primary) {
        for (final part in ['anisette', host, _mac]) {
          dir = p.join(dir, part);
          if (_type(dir) != FileSystemEntityType.directory) throw _unsafe;
        }
      }
      final state = File(p.join(dir, 'state.plist'));
      if (_type(state.path) != FileSystemEntityType.file ||
          state.lengthSync() > 65536)
        throw _unsafe;
      final data = state.readAsBytesSync();
      final plist = XmlDocument.parse(utf8.decode(data)).rootElement;
      if (plist.name.qualified != 'plist') throw _unsafe;
      final dict = plist.childElements.single;
      if (dict.name.qualified != 'dict') throw _unsafe;
      final fields = dict.childElements.toList();
      if (fields.length != 4) throw _unsafe;
      final lengths = <String, int>{};
      for (var i = 0; i < fields.length; i += 2) {
        if (fields[i].name.qualified != 'key' ||
            fields[i + 1].name.qualified != 'data' ||
            fields[i].childElements.isNotEmpty ||
            fields[i + 1].childElements.isNotEmpty) {
          throw _unsafe;
        }
        final value = fields[i + 1].innerText.replaceAll(RegExp(r'\s'), '');
        final bytes = base64Decode(value);
        if (base64Encode(bytes) != value) throw _unsafe;
        lengths[fields[i].innerText] = bytes.length;
      }
      if (lengths['keychain_identifier'] != 16 ||
          (lengths['adi_pb'] ?? 0) <= 0) {
        throw _unsafe;
      }
      return (host, sha256.convert(data));
    } catch (_) {
      throw _unsafe;
    }
  }

  Future<T> withAvailableService<T>(
    Directory sidelightHome,
    Future<T> Function() action,
  ) => _exclusive(sidelightHome, action, login: false);

  Future<T> withLoginLock<T>(Directory home, Future<T> Function() action) =>
      _exclusive(home, action, login: true);

  Future<T> _exclusive<T>(
    Directory sidelightHome,
    Future<T> Function() action, {
    required bool login,
  }) async {
    final type = _type(sidelightHome.path);
    if (type != FileSystemEntityType.directory) throw _unsafe;
    final home = Directory(sidelightHome.resolveSymbolicLinksSync());
    // POSIX file locks are per process. Also guard concurrent callers in
    // the app isolate, before opening a second handle to the same file.
    final key = Platform.isWindows ? home.path.toLowerCase() : home.path;
    if (!_running.add(key)) throw _busy;
    RandomAccessFile? handle;
    var locked = false;
    try {
      final lock = File('${home.path}.signing.lock');
      if (_type(lock.path) == FileSystemEntityType.notFound) {
        try {
          lock.createSync(exclusive: true);
        } on PathExistsException {
          // Another process created the lock file. The lock decides ownership.
        }
      }
      if (_type(lock.path) != FileSystemEntityType.file) throw _unsafe;
      handle = lock.openSync(mode: FileMode.append);
      try {
        handle.lockSync(FileLock.exclusive);
        locked = true;
      } on FileSystemException {
        throw _busy;
      }
      if (login) {
        // Only the dedicated user-initiated window may negotiate a new route.
        _activeHost(home);
        return await action();
      }
      final route = _savedRoute(home);
      await _check(route.$1);
      if (_savedRoute(home) != route) throw _unsafe;
      return await action();
    } finally {
      try {
        if (locked) handle!.unlockSync();
      } finally {
        _running.remove(key);
        handle?.closeSync();
      }
    }
  }
}
