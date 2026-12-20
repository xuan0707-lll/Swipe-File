/// Fetch the latest release manifest directly, then check the platform
/// download against its SHA-256. No requests until a check or download.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Shared by the project link and release checker. Public downloads require a public release.
const updateRepository = 'xuan0707-lll/Swipe-File';

Uri latestManifestUri([String repository = updateRepository]) =>
    Uri.https('github.com', '/$repository/releases/latest/download/latest.json');

class UpdateException implements Exception {
  final String message;
  final bool canUseBrowser;
  const UpdateException(this.message, {this.canUseBrowser = false});
  @override
  String toString() => message;
}

/// Semantic version order (https://semver.org): build metadata ignored,
/// a pre-release ranks below its release. Leading "v" is accepted.
int compareVersions(String a, String b) {
  (List<int>, List<String>) parse(String v) {
    var text = v.trim();
    if (text.startsWith('v') || text.startsWith('V')) text = text.substring(1);
    text = text.split('+').first;
    final dash = text.indexOf('-');
    final core = dash < 0 ? text : text.substring(0, dash);
    final pre = dash < 0 ? <String>[] : text.substring(dash + 1).split('.');
    final numbers = core.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    while (numbers.length < 3) {
      numbers.add(0);
    }
    return (numbers, pre);
  }

  final (an, ap) = parse(a);
  final (bn, bp) = parse(b);
  for (var i = 0; i < 3; i++) {
    if (an[i] != bn[i]) return an[i].compareTo(bn[i]);
  }
  if (ap.isEmpty && bp.isEmpty) return 0;
  if (ap.isEmpty) return 1; // A release outranks its pre-releases.
  if (bp.isEmpty) return -1;
  for (var i = 0; i < ap.length && i < bp.length; i++) {
    final x = int.tryParse(ap[i]), y = int.tryParse(bp[i]);
    final order = x != null && y != null
        ? x.compareTo(y)
        : x != null
            ? -1
            : y != null
                ? 1
                : ap[i].compareTo(bp[i]);
    if (order != 0) return order;
  }
  return ap.length.compareTo(bp.length);
}

int? _bytes(Object? value) =>
    value is int && value > 0 && value <= 1 << 43 ? value : null;

class UpdateOffer {
  final int? appBytes, downloadBytes, previousBytes;
  final String? previousVersion;
  final String version, notes, platform;
  final Uri? download;
  final String? sha256;
  final Uri page;
  const UpdateOffer({
    this.appBytes,
    this.downloadBytes,
    this.previousVersion,
    this.previousBytes,
    required this.version,
    required this.notes,
    required this.platform,
    required this.download,
    required this.sha256,
    required this.page,
  });

  /// iPhone cannot install by itself: it only shows the notes page.
  bool get installable => download != null && sha256 != null;

  Map<String, Object?> toJson() => {
        'version': version,
        'notes': notes,
        'platform': platform,
        'download': download?.toString(),
        'sha256': sha256,
        'page': page.toString(),
        if (appBytes != null) 'appBytes': appBytes,
        if (downloadBytes != null) 'downloadBytes': downloadBytes,
        if (previousBytes != null) 'previousBytes': previousBytes,
        if (previousVersion != null) 'previousVersion': previousVersion,
      };

  static UpdateOffer? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return UpdateOffer(
        version: json['version'] as String,
        notes: json['notes'] as String,
        platform: json['platform'] as String,
        download: json['download'] == null ? null : Uri.parse(json['download'] as String),
        sha256: json['sha256'] as String?,
        page: Uri.parse(json['page'] as String),
        appBytes: _bytes(json['appBytes']),
        downloadBytes: _bytes(json['downloadBytes']),
        previousBytes: _bytes(json['previousBytes']),
        previousVersion: json['previousVersion'] is String ? json['previousVersion'] : null,
      );
    } catch (_) {
      return null;
    }
  }
}

class UpdateCancel {
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void cancel() => _cancelled = true;
}

final _hex = RegExp(r'^[0-9a-f]{64}$');

// Downloads only over HTTPS (loopback HTTP is allowed for local tests).
bool _allowed(Uri? uri) =>
    uri != null &&
    uri.host.isNotEmpty &&
    (uri.scheme == 'https' ||
        (uri.scheme == 'http' && (uri.host == '127.0.0.1' || uri.host == 'localhost')));

class UpdateChecker {
  static const interval = Duration(hours: 24);
  final String currentVersion, platform;
  final File stateFile;
  final Uri manifest;
  final DateTime Function() clock;

  UpdateChecker({
    required this.currentVersion,
    required this.platform,
    required this.stateFile,
    Uri? manifest,
    DateTime Function()? clock,
  })  : manifest = manifest ?? latestManifestUri(),
        clock = clock ?? DateTime.now;

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'InspirationInbox/$currentVersion';

  Future<HttpClientResponse> _request(HttpClient client, Uri uri) async {
    var local = uri.scheme == 'http';
    for (var hop = 0; hop <= 5; hop++) {
      if (!_allowed(uri) || uri.userInfo.isNotEmpty || (!local && uri.scheme != 'https')) {
        throw const UpdateException('更新地址无效。');
      }
      if (uri.scheme == 'https') local = false;
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (!response.isRedirect) return response;
      final link = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(const Duration(seconds: 10));
      if (link == null || link.isEmpty) throw const UpdateException('缺少更新跳转地址。');
      uri = uri.resolve(link);
    }
    throw const UpdateException('更新跳转次数过多。');
  }

  Future<List<int>> _get(HttpClient client, Uri uri) async {
    final response = await _request(client, uri);
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw UpdateException('HTTP ${response.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      bytes.addAll(chunk);
      if (bytes.length > 1024 * 1024) throw const UpdateException('响应过大。');
    }
    return bytes;
  }

  /// Manual check. Returns null when already up to date.
  Future<UpdateOffer?> check() async {
    try {
      final offer = await _fetch();
      _save(offer);
      return offer;
    } catch (_) {
      _save(null, failed: true);
      throw const UpdateException('暂时无法检查更新，请稍后再试。');
    }
  }

  /// Used only for the settings badge when a phone cannot reach the server.
  /// A stale entry alone must never cause a prompt.
  UpdateOffer? get savedOffer => _newerOffer(_load());

  UpdateOffer? _newerOffer(Map<String, dynamic> state) {
    final cached = UpdateOffer.fromJson(state['offer']);
    return cached != null &&
            cached.platform == platform &&
            compareVersions(cached.version, currentVersion) > 0
        ? cached
        : null;
  }

  /// Check for a newer release whenever the app opens or returns to the
  /// foreground so an update published later the same day is never hidden
  /// by an earlier "up to date" or failed check (on desktop or mobile).
  Future<UpdateOffer?> checkAutomatically() async {
    try {
      return await check();
    } on UpdateException {
      return null;
    }
  }

  Future<UpdateOffer?> _fetch() async {
    final client = _client();
    try {
      final latest = jsonDecode(utf8.decode(await _get(client, manifest))) as Map;
      final version = latest['version'] as String;
      final tag = version.replaceFirst(RegExp(r'^[vV]'), '');
      if (!RegExp(r'^\d+\.\d+\.\d+(?:-[\w.-]+)?(?:\+[\w.-]+)?$').hasMatch(tag)) {
        throw const UpdateException('版本号无效。');
      }
      if (compareVersions(version, currentVersion) <= 0) return null;
      final page = Uri.https('github.com', '/$updateRepository/releases/tag/v$tag');
      final notes = latest['notes'] as String? ?? '';
      final sizes = latest['sizes'];
      final entry = sizes is Map ? sizes[platform] : null;
      final size = entry is Map ? entry : const {};
      Uri? url;
      String? hash;
      if (platform != 'ios') {
        final file = (latest['assets'] as Map?)?[platform];
        if (file is! Map) return null;
        url = Uri.tryParse('${file['url']}');
        hash = '${file['sha256']}'.toLowerCase();
        if (!_allowed(url) || url!.userInfo.isNotEmpty || !_hex.hasMatch(hash)) {
          throw const UpdateException('更新文件信息无效。');
        }
      }
      return UpdateOffer(
        version: version,
        notes: notes,
        platform: platform,
        download: url,
        sha256: hash,
        page: page,
        appBytes: _bytes(size['appBytes']),
        downloadBytes: url == null ? null : _bytes(size['downloadBytes']),
        previousBytes: _bytes(size['previousBytes']),
        previousVersion: size['previousVersion'] is String ? size['previousVersion'] : null,
      );
    } finally {
      client.close(force: true);
    }
  }

  Map<String, dynamic> _load() {
    try {
      return Map<String, dynamic>.from(jsonDecode(stateFile.readAsStringSync()) as Map);
    } catch (_) {
      return {};
    }
  }

  void _save(UpdateOffer? offer, {bool failed = false}) {
    try {
      final previous = _load();
      stateFile.parent.createSync(recursive: true);
      final next = File('${stateFile.path}.new');
      next.writeAsStringSync(jsonEncode({
        'checked': clock().toUtc().toIso8601String(),
        'offer': failed ? previous['offer'] : offer?.toJson(),
      }), flush: true);
      next.renameSync(stateFile.path);
    } catch (_) {
      // Throttle state is best effort.
    }
  }

  /// Streams to `<target>.part` while hashing; renames only after the
  /// SHA-256 matches. A mismatch or cancel leaves nothing behind.
  Future<File> download(
    UpdateOffer offer,
    File target, {
    void Function(int received, int? total)? onProgress,
    UpdateCancel? cancel,
  }) async {
    if (!offer.installable || !_allowed(offer.download)) {
      throw const UpdateException('这个平台需要按原方式重新安装。');
    }
    target.parent.createSync(recursive: true);
    // Returning from the Android permission panel must not download the
    // entire APK again. Always re-check its bytes before giving it to Android.
    if (platform == 'android' && offer.platform == 'android' &&
        FileSystemEntity.typeSync(target.path, followLinks:false) == FileSystemEntityType.file) {
      final digest = await sha256.bind(target.openRead()).first;
      if (cancel?.cancelled == true) throw const UpdateException('已取消下载。');
      if (digest.toString() == offer.sha256) {
        final length = target.lengthSync();
        onProgress?.call(length, length);
        return target;
      }
    }
    final part = File('${target.path}.part');
    if (FileSystemEntity.isLinkSync(part.path)) {
      throw const UpdateException('下载目录不可用，请检查本机存储后重试。');
    }
    IOSink? sink;
    const maxAttempts = 3;
    try {
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        final client = _client();
        try {
          final response = await _request(client, offer.download!);
          if (response.statusCode != 200) {
            await response.drain<void>();
            throw UpdateException('下载服务器返回 ${response.statusCode}，请稍后重试。', canUseBrowser: true);
          }
          final total = response.contentLength >= 0 ? response.contentLength : offer.downloadBytes;
          final output = AccumulatorSink<Digest>();
          final hasher = sha256.startChunkedConversion(output);
          sink = part.openWrite();
          var received = 0;
          await for (final chunk in response.timeout(const Duration(seconds: 60))) {
            if (cancel?.cancelled == true) throw const UpdateException('已取消下载。');
            hasher.add(chunk);
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(received, total);
            if (cancel?.cancelled == true) throw const UpdateException('已取消下载。');
          }
          hasher.close();
          await sink.flush();
          await sink.close();
          sink = null;
          if (output.events.single.toString() != offer.sha256) {
            throw const UpdateException('下载的文件未通过校验，未安装。');
          }
          if (target.existsSync()) target.deleteSync();
          return part.renameSync(target.path);
        } on UpdateException {
          rethrow;
        } on FileSystemException {
          throw const UpdateException('安装包写入失败，请检查设备的可用空间后重试。');
        } on TimeoutException {
          if (attempt == maxAttempts || cancel?.cancelled == true) {
            throw const UpdateException('下载超时，请切换网络或使用浏览器下载。', canUseBrowser: true);
          }
        } on IOException {
          if (attempt == maxAttempts || cancel?.cancelled == true) {
            throw const UpdateException('未能完整下载安装包，请检查网络或使用浏览器下载。', canUseBrowser: true);
          }
        } finally {
          client.close(force: true);
          try {
            await sink?.close();
          } on FileSystemException {
            // Preserve the original failure.
          }
          sink = null;
        }
        try {
          if (part.existsSync()) part.deleteSync();
        } on FileSystemException {}
        await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
      }
      throw const UpdateException('下载失败，请稍后再试或使用浏览器下载。', canUseBrowser: true);
    } on UpdateException {
      rethrow;
    } catch (_) {
      throw const UpdateException('下载失败，请稍后再试或使用浏览器下载。', canUseBrowser: true);
    } finally {
      try {
        if (part.existsSync()) part.deleteSync();
      } on FileSystemException {
        // Cleanup is best effort. The incomplete file is never installed.
      }
    }
  }
}

class AccumulatorSink<T> implements Sink<T> {
  final events = <T>[];
  @override
  void add(T event) => events.add(event);
  @override
  void close() {}
}
