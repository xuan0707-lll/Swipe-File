/// In-app update check. Reads GitHub `releases/latest` and the release's
/// `latest.json`, picks this platform's file and verifies it with SHA-256.
/// No network access until a check or download is started.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Shared by the project link and release checker. Public downloads require a public release.
const updateRepository = 'xuan0707-lll/inspiration-next';

Uri latestReleaseUri([String repository = updateRepository]) =>
    Uri.https('api.github.com', '/repos/$repository/releases/latest');

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);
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

class UpdateOffer {
  final String version, notes, platform;
  final Uri? download;
  final String? sha256;
  final Uri page;
  const UpdateOffer({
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
  final Uri releases;
  final DateTime Function() clock;

  UpdateChecker({
    required this.currentVersion,
    required this.platform,
    required this.stateFile,
    Uri? releases,
    DateTime Function()? clock,
  })  : releases = releases ?? latestReleaseUri(),
        clock = clock ?? DateTime.now;

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'InspirationInbox/$currentVersion';

  Future<HttpClientResponse> _request(HttpClient client, Uri uri, {bool api = false}) async {
    var local = uri.scheme == 'http';
    for (var hop = 0; hop <= 5; hop++) {
      if (!_allowed(uri) || uri.userInfo.isNotEmpty || (!local && uri.scheme != 'https')) {
        throw const UpdateException('更新地址无效。');
      }
      if (uri.scheme == 'https') local = false;
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      if (api) {
        request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
        request.headers.set('X-GitHub-Api-Version', '2022-11-28');
      }
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (!response.isRedirect) return response;
      final link = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(const Duration(seconds: 10));
      if (link == null || link.isEmpty) throw const UpdateException('缺少更新跳转地址。');
      uri = uri.resolve(link);
    }
    throw const UpdateException('更新跳转次数过多。');
  }

  Future<List<int>> _get(HttpClient client, Uri uri, {bool api = false}) async {
    final response = await _request(client, uri, api: api);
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

  /// At most once every 24 hours; failures are silent and also count.
  /// Within the interval the last result is reused if it is still newer.
  Future<UpdateOffer?> checkAutomatically() async {
    final state = _load();
    final last = DateTime.tryParse('${state['checked']}');
    final now = clock();
    if (last != null && !last.isAfter(now) && now.difference(last) < interval) {
      final cached = UpdateOffer.fromJson(state['offer']);
      return cached != null &&
              cached.platform == platform &&
              compareVersions(cached.version, currentVersion) > 0
          ? cached
          : null;
    }
    try {
      return await check();
    } on UpdateException {
      return null;
    }
  }

  Future<UpdateOffer?> _fetch() async {
    final client = _client();
    try {
      final release =
          jsonDecode(utf8.decode(await _get(client, releases, api: true))) as Map;
      final page = Uri.parse(release['html_url'] as String);
      final asset = (release['assets'] as List)
          .whereType<Map>()
          .firstWhere((a) => a['name'] == 'latest.json');
      final latest = jsonDecode(
        utf8.decode(await _get(client, Uri.parse(asset['browser_download_url'] as String))),
      ) as Map;
      final version = latest['version'] as String;
      if (compareVersions(version, currentVersion) <= 0) return null;
      final notes = (latest['notes'] as String?) ?? (release['body'] as String?) ?? '';
      if (platform == 'ios') {
        return UpdateOffer(
          version: version,
          notes: notes,
          platform: platform,
          download: null,
          sha256: null,
          page: page,
        );
      }
      final file = (latest['assets'] as Map?)?[platform];
      if (file is! Map) return null;
      final url = Uri.tryParse('${file['url']}');
      final hash = '${file['sha256']}'.toLowerCase();
      if (!_allowed(url) || !_hex.hasMatch(hash)) return null;
      return UpdateOffer(
        version: version,
        notes: notes,
        platform: platform,
        download: url,
        sha256: hash,
        page: page,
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
    final part = File('${target.path}.part');
    final client = _client();
    IOSink? sink;
    try {
      final response = await _request(client, offer.download!);
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw const UpdateException('下载失败，请稍后再试。');
      }
      final total = response.contentLength >= 0 ? response.contentLength : null;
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
    } catch (_) {
      throw const UpdateException('下载失败，请稍后再试。');
    } finally {
      await sink?.close();
      client.close(force: true);
      if (part.existsSync()) part.deleteSync();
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
