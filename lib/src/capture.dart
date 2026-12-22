part of '../inspiration_core.dart';

typedef Json = Map<String, dynamic>;
String _digest(String s) => sha256.convert(utf8.encode(s)).toString();
bool _tooBig(String s, int limit) =>
    s.length > limit || utf8.encode(s).length > limit;
const _maxMd = 1048576;
final _idPattern = RegExp(r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$');
String _uuid() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final s = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  return [
    s.substring(0, 8),
    s.substring(8, 12),
    s.substring(12, 16),
    s.substring(16, 20),
    s.substring(20)
  ].join('-');
}

String _requiredString(Json map, String field, int limit) {
  final s = map[field];
  if (s is! String || s.contains('\u0000') || _tooBig(s, limit))
    throw FormatException('字段不合法 $field');
  return s;
}

class Capture {
  final String id, url, note, createdAt;
  Capture._(this.id, this.url, this.note, this.createdAt);
  factory Capture.fromJson(Json data) {
    final id = _requiredString(data, 'id', 36),
        url = _requiredString(data, 'url', 4096);
    final note = _requiredString(data, 'note', 4096),
        date = _requiredString(data, 'createdAt', 40);
    if (data['version'] != 1 ||
        !_idPattern.hasMatch(id) ||
        !date.endsWith('Z') ||
        DateTime.tryParse(date) == null ||
        !_validUrl(url)) {
      throw const FormatException('无法识别这条收藏。');
    }
    return Capture._(id, url, note, date);
  }
  static bool _validUrl(String s) {
    if (!RegExp(r'^https://[a-z0-9.-]+/[^/\s][^\s]*$', caseSensitive: false)
            .hasMatch(s) ||
        s.contains('\\')) return false;
    final u = Uri.tryParse(s);
    if (u == null ||
        u.hasPort ||
        u.userInfo.isNotEmpty ||
        u.host.startsWith('.') ||
        u.host.contains('..')) return false;
    final allowed = const [
      'douyin.com',
      'iesdouyin.com',
      'xiaohongshu.com',
      'xhslink.cn',
      'xhslink.com',
      'bilibili.com',
      'b23.tv',
      'mp.weixin.qq.com',
    ].any((d) => u.host == d || u.host.endsWith('.$d'));
    if (!allowed) return false;
    if (u.host == 'mp.weixin.qq.com' || u.host.endsWith('.mp.weixin.qq.com')) {
      final path = u.path.replaceFirst(RegExp(r'/$'), '');
      if (RegExp(r'^/s/[A-Za-z0-9_-]+$').hasMatch(path)) return true;
      if (path == '/s') {
        final q = u.queryParameters;
        return (q['__biz'] ?? '').isNotEmpty &&
            (q['mid'] ?? '').isNotEmpty &&
            (q['sn'] ?? '').isNotEmpty;
      }
      return false;
    }
    return true;
  }

  factory Capture.fromShare(String text, {String note = ''}) {
    if (_tooBig(text, 32768)) throw const FormatException('请仅复制分享链接。');
    for (final m in RegExp(
            r'''(?<![A-Za-z0-9+.-])https?://[^\s<>"'，。；、！？）》】」』“”‘’【（《「『…]+''',
            caseSensitive: false)
        .allMatches(text)) {
      final url = m[0]!
          .replaceFirst(RegExp(r'[.,;:!?\)\]\}]+$'), '')
          .replaceFirstMapped(
              RegExp(r'^http://(xhslink\.(?:com|cn)|mp\.weixin\.qq\.com)/',
                  caseSensitive: false),
              (m) => 'https://${m[1]}/');
      if (_validUrl(url))
        return Capture.fromJson({
          'id': _uuid(),
          'url': url,
          'note': note,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'version': 1
        });
    }
    throw const FormatException('请复制抖音、小红书、B 站或公众号的作品链接。');
  }
  Json toJson() => {
        'id': id,
        'url': url,
        'note': note,
        'createdAt': createdAt,
        'version': 1
      };
  // Keep meaningful query parameters (e.g. multipart Bilibili videos).
  String get key => _digest(url.split('#').first);
}

/// Extract only the transcript (or OCR), excluding source, notes and outline.
/// Parse Markdown for visible text; never write this representation back to disk.
String plainCopy(String source) {
  final s = source
      .replaceAll('\r\n', '\n')
      .replaceFirst(RegExp(r'^---\n[\s\S]*?\n---\n'), '');
  final match = RegExp(
    '^##[ \\t]+(?:${NoteFormat.pattern(NoteFormat.transcripts)})[ \\t]*\$',
    multiLine: true,
  ).firstMatch(s);
  // Notes typed under the title are kept outside the copied text, even in
  // free-form notes and in entries created by the previous version.
  final body = match == null
      ? s.replaceFirst(
          RegExp(
            '^##[ \\t]+(?:${NoteFormat.pattern(['remark'])})[ \\t]*\\n[\\s\\S]*?(?=^##[ \\t]+|(?![\\s\\S]))',
            multiLine: true,
          ),
          '',
        )
      : s
          .substring(match.end)
          .split(RegExp(r'^##[ \t]+', multiLine: true))
          .first;
  final blocks = md.Document(encodeHtml: false).parseLines(body.split('\n'));
  String content(md.Node n) {
    if (n is md.Text) return n.text;
    if (n is! md.Element) return '';
    if (n.tag == 'img' || (match != null && RegExp('^h[1-6]').hasMatch(n.tag)))
      return '';
    if (match != null &&
        n.tag == 'blockquote' &&
        (n.textContent.trim().startsWith('本机自动转写') ||
            n.textContent.trim().startsWith('按原帖图片顺序识别'))) return '';
    if (n.tag == 'br') return '\n';
    return (n.children ?? [])
        .map(content)
        .join(['ol', 'ul', 'blockquote'].contains(n.tag) ? '\n' : '');
  }

  return blocks
      .map(content)
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .join('\n\n');
}
