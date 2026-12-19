part of 'controller.dart';

/// The worker accepts only single works. Compare stable work IDs rather than
/// share tokens, but retain the parameters needed to read the selected work.
typedef _BrowserWork = ({String identity, String url});

final _webAddress = RegExp(
  r'^https://([a-z0-9.-]+)(/[^?#]*)?(?:[?#].*)?$',
  caseSensitive: false,
);
final _douyinPath = RegExp(r'^/(?:share/|m/)?(video|note)/([0-9]+)/?$');
final _biliPath = RegExp(r'^/video/(BV[a-zA-Z0-9]+|av[0-9]+)/?$');
final _redNotePath = RegExp(
  r'^/(?:explore|discovery/item|search_result|user/profile/[0-9a-fA-F]+)/([0-9a-fA-F]+)/?$',
);

_BrowserWork? _browserWork(String text) {
  if (text.isEmpty ||
      text.length > 4096 ||
      RegExp(r'[\s\x00-\x1f\x7f\\<>"]').hasMatch(text))
    return null;
  // Inspect the raw authority and path. Uri normalizes :443 and ../ away.
  final match = _webAddress.firstMatch(text);
  if (match == null) return null;
  final path = match[2] ?? '/';
  try {
    final query = Uri.parse(text).queryParametersAll;
    switch (match[1]!.toLowerCase()) {
      case 'douyin.com':
      case 'www.douyin.com':
      case 'jingxuan.douyin.com':
      case 'm.douyin.com':
      case 'www.iesdouyin.com':
      case 'iesdouyin.com':
        final work = _douyinPath.firstMatch(path);
        final modal = query['modal_id'];
        if (modal != null &&
            (modal.length != 1 ||
                !RegExp(r'^[0-9]+$').hasMatch(modal.single))) {
          return null;
        }
        final id = modal?.single ?? work?[2];
        if (id == null) return null;
        final type = modal == null ? work![1] : 'video';
        return (identity: 'dy:$id', url: 'https://www.douyin.com/$type/$id');
      case 'www.bilibili.com':
      case 'bilibili.com':
      case 'm.bilibili.com':
        final id = _biliPath.firstMatch(path)?[1];
        final part = query['p'] ?? const ['1'];
        if (id == null ||
            part.length != 1 ||
            !RegExp(r'^[1-9][0-9]{0,5}$').hasMatch(part.single))
          return null;
        final suffix = query.containsKey('p') ? '?p=${part.single}' : '';
        final url = 'https://www.bilibili.com/video/$id$suffix';
        return (identity: 'bili:$id:${part.single}', url: url);
      case 'www.xiaohongshu.com':
      case 'xiaohongshu.com':
        final id = _redNotePath.firstMatch(path)?[1]?.toLowerCase();
        if (id == null) return null;
        final params = <String, String>{};
        for (final key in ['xsec_token', 'xsec_source']) {
          final values = query[key];
          if (values == null) continue;
          if (values.length != 1) return null;
          if (values.single.isNotEmpty) params[key] = values.single;
        }
        final url = Uri.https(
          'www.xiaohongshu.com',
          '/explore/$id',
          params.isEmpty ? null : params,
        ).toString();
        if (url.length > 4096) return null;
        return (identity: 'xhs:$id', url: url);
      default:
        return null;
    }
  } on FormatException {
    return null;
  }
}

enum _WebResult {
  added('已加入待处理'),
  pending('已在待处理列表中'),
  exists('文案已入库'),
  failed('此前处理失败，请在电脑的待处理中重试'),
  invalid('请打开单条抖音、小红书或哔哩哔哩作品'),
  error('未能确认保存，请稍后重试');

  const _WebResult(this.message);
  final String message;
  Map<String, String> toJson() => {'status': name, 'message': message};
}

extension BrowserCapture on LibraryModel {
  /// Look at this library once per batch, including phone and clipboard jobs
  /// which may still carry tracking parameters or different share URLs.
  Map<String, _WebResult> _browserIndex() {
    final index = <String, _WebResult>{};
    for (final row in library.pending) {
      final status = row['phase'] == 'retry' && row['tries'] >= 5
          ? _WebResult.failed
          : _WebResult.pending;
      final capture = Capture.fromJson(jsonDecode(row['payload']));
      final key = _browserWork(capture.url)?.identity;
      if (key != null && index[key] != _WebResult.pending) index[key] = status;
    }
    for (final doc in library.search()) {
      index[doc.id] = _WebResult.exists;
      final source =
          _browserWork(doc.field('原分享链接')) ?? _browserWork(doc.field('来源'));
      if (source != null) index[source.identity] = _WebResult.exists;
    }
    return index;
  }

  Map<String, dynamic> importBrowserLinks(List<String> urls) {
    if (urls.length > 100) throw ArgumentError('每批最多导入 100 条作品。');
    if (urls.isEmpty) return {'results': []};
    final index = _closed || !library.desktop ? null : _browserIndex();
    final results = <Map<String, String>>[];
    var added = false;
    var stamp = DateTime.now().toUtc();
    for (final text in urls) {
      if (index == null) {
        results.add(_WebResult.error.toJson());
        continue;
      }
      final work = _browserWork(text);
      if (work == null) {
        results.add(_WebResult.invalid.toJson());
        continue;
      }
      try {
        // The queue orders ISO stamps lexically then by UUID. Keep six
        // fractional digits even on clocks with millisecond precision.
        stamp = stamp.add(const Duration(microseconds: 1));
        if (stamp.microsecond == 0)
          stamp = stamp.add(const Duration(microseconds: 1));
        final capture = Capture.fromJson({
          ...Capture.fromShare(work.url).toJson(),
          'url': work.url,
          'createdAt': stamp.toIso8601String(),
        });
        final duplicate = index[capture.key] ?? index[work.identity];
        if (duplicate != null) {
          results.add(duplicate.toJson());
          continue;
        }
        library.enqueue(capture);
        if (library.phase(capture.id) != 'queued') {
          results.add(_WebResult.error.toJson());
          continue;
        }
        index[work.identity] = _WebResult.pending;
        results.add(_WebResult.added.toJson());
        added = true;
      } catch (_) {
        // A failed write must not turn into a success or abort other items.
        results.add(_WebResult.error.toJson());
      }
    }
    if (added) {
      _load();
      unawaited(_process());
    }
    return {'results': results};
  }
}
