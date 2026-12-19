part of '../inspiration_core.dart';

/// Section names, order and legacy aliases. The definition lives in
/// worker/note_format.json, shared with the Python worker. [source] embeds a
/// verbatim copy because the phone has no worker directory. Regenerate it with
/// `dart run tool/note_format.dart` after editing the JSON.
class NoteFormat {
  NoteFormat._();

  static const source = _noteFormatSource;
  static final Map<String, dynamic> _spec = jsonDecode(source);
  static final _sections = [
    for (final item in _spec['sections'] as List) item as Map<String, dynamic>
  ];
  static final _canonical = <String, String>{
    for (final item in _sections) ...{
      item['name'] as String: item['name'] as String,
      for (final old in (item['legacy'] as List?) ?? const [])
        old as String: item['name'] as String,
    }
  };

  /// Current name of section [id], e.g. `transcript` → 视频文案转写.
  static String name(String id) =>
      _sections.firstWhere((s) => s['id'] == id)['name'] as String;

  /// Current and legacy names of section [id].
  static List<String> names(String id) {
    final item = _sections.firstWhere((s) => s['id'] == id);
    return [item['name'] as String, ...((item['legacy'] as List?) ?? const [])]
        .cast<String>();
  }

  /// The current name for a known heading (current or legacy), else null.
  static String? canonical(String heading) => _canonical[heading.trim()];

  /// Regular expression alternation matching every name of the sections.
  static String pattern(Iterable<String> ids) =>
      ids.expand(names).map(RegExp.escape).join('|');

  /// Section ids in display order. `cover` is the cover image without heading.
  static List<String> get order => (_spec['order'] as List).cast<String>();

  static String? idOf(String heading) {
    final current = canonical(heading);
    if (current == null) return null;
    return _sections.firstWhere((s) => s['name'] == current)['id'] as String;
  }

  static List<String> _ids(String key) => (_spec[key] as List).cast<String>();
  static List<String> get transcripts => _ids('transcripts');
  static List<String> get digest => _ids('digest');
  static Set<String> get retiredDigest => _ids('retired_digest').toSet();
  static Set<String> get fillable => _ids('fillable').map(name).toSet();

  static String cover(String kind) => (_spec['cover'] as Map)[kind] as String;
  static Set<String> get coverLabels =>
      (_spec['cover'] as Map).values.cast<String>().toSet();

  static String folder(String id) =>
      ((_spec['folders'] as Map)[id] as Map)['name'] as String;
  static List<String> folderLegacy(String id) =>
      (((_spec['folders'] as Map)[id] as Map)['legacy'] as List).cast<String>();
}
