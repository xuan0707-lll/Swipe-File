part of '../inspiration_core.dart';

// Logical paths use '/' on every platform. Only validated components are
// passed to path.join. In particular, never trust host OS basename semantics
// to reject a Windows path on iOS or vice versa.
const _platforms = ['小红书', '哔哩哔哩', '抖音', '公众号'];
final _reserved = {
  '全部文案',
  '最近收藏',
  '待处理',
  NoteFormat.folder('visual'),
  ...NoteFormat.folderLegacy('visual'),
  '附件',
  '冲突备份'
};
const _legacy = {'视频文案', '图文素材', '特别关注', '我的收藏'};
final _illegal = RegExp(r'[\x00-\x1F/\\:*?"<>|]');
final _device = RegExp(
    r'^(?:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[0-9¹²³]|LPT[0-9¹²³])(?: *\.|$)',
    caseSensitive: false);
int _depth(String path) => path.isEmpty ? 0 : path.split('/').length;
String _parent(String path) =>
    path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';
String _join(String parent, String child) =>
    parent.isEmpty ? child : '$parent/$child';
bool _below(String path, String folder) =>
    path == folder || path.startsWith('$folder/');
void _checkName(String name) {
  if (name.isEmpty ||
      _reserved.contains(name) ||
      name.trim() != name ||
      name.startsWith('.') ||
      name.endsWith('.') ||
      _illegal.hasMatch(name) ||
      _device.hasMatch(name) ||
      name.runes.length > 64) {
    throw const FormatException('请换一个不含保留名称或特殊符号的文件夹名称，最多 64 个字。');
  }
}

void _checkPath(String path) {
  if (path.isEmpty) return;
  if (_tooBig(path, 768) || _depth(path) > 16)
    throw const FormatException('文件夹路径过长或超过 16 层。');
  for (final name in path.split('/')) {
    _checkName(name);
  }
}

String _platform(String raw) => switch (raw.toLowerCase().replaceAll(' ', '')) {
      'b站' || 'bilibili' => '哔哩哔哩',
      'douyin' => '抖音',
      'xiaohongshu' => '小红书',
      '微信公众号' || '公众号' || 'wechat' || 'weixin' => '公众号',
      _ => raw
    };

/// The source a platform field or a share URL host belongs to, or ''.
String sourcePlatform(String raw) {
  final name = _platform(raw.trim());
  if (_platforms.contains(name)) return name;
  final host = (Uri.tryParse(raw.trim())?.host ?? '').isNotEmpty
      ? Uri.parse(raw.trim()).host
      : raw.trim().toLowerCase();
  bool on(String domain) => host == domain || host.endsWith('.$domain');
  if (on('douyin.com') || on('iesdouyin.com')) return '抖音';
  if (on('xiaohongshu.com') || on('xhslink.com')) return '小红书';
  if (on('bilibili.com') || on('b23.tv')) return '哔哩哔哩';
  if (on('mp.weixin.qq.com')) return '公众号';
  return '';
}

String _documentSource(Document d) {
  final named = sourcePlatform(d.field('平台'));
  return named.isNotEmpty ? named : sourcePlatform(d.field('来源'));
}

/// Folder membership is independent of a note's content revision. Each
/// change has its own clock. Two devices can move a note and edit its text
/// offline without either change discarding the other. Removed paths keep a
/// forwarding entry for paired devices that missed the rename.
class _Rule {
  final String key, value;
  final int stamp;
  const _Rule(this.key, this.value, this.stamp);
  bool get folder => key.startsWith('f/');
  bool get color => key.startsWith('c/');
  bool get retired => folder && value.startsWith('>');
  String get path => key.substring(2);
  bool wins(_Rule? before) =>
      before == null ||
      stamp > before.stamp ||
      (stamp == before.stamp && value.compareTo(before.value) > 0);
  factory _Rule.decode(String key, dynamic row) {
    if (row is! List ||
        row.length != 2 ||
        row[0] is! String ||
        row[1] is! int ||
        row[1] < 0 ||
        row[1] > DateTime.now().microsecondsSinceEpoch + 31536000000000 ||
        key.length < 3 ||
        key[1] != '/') throw const FormatException('文件夹信息无效。');
    final r = _Rule(key, row[0], row[1]);
    switch (key[0]) {
      case 'f':
        _checkPath(r.path);
        if (r.retired) {
          _checkPath(r.value.substring(1));
        } else if (!RegExp(r'^[0-9]{1,9}$').hasMatch(r.value)) {
          throw const FormatException('文件夹顺序无效。');
        }
      case 'd':
        if (!_validKey.hasMatch(r.path)) throw const FormatException('文案编号无效。');
        _checkPath(r.value);
      case 'a':
        if (!_platforms.contains(r.path))
          throw const FormatException('归档来源无效。');
        _checkPath(r.value);
      case 'c':
        _checkPath(r.path);
        if (r.value.isNotEmpty &&
            (r.value == 'gray' || !Library.folderColorNames.contains(r.value)))
          throw const FormatException('文件夹颜色无效。');
      default:
        throw const FormatException('文件夹信息无效。');
    }
    return r;
  }

  // Keep damaged rows on disk. A valid folder with broken ordering should
  // still be scanned, but invalid paths must never reach the filesystem.
  static _Rule? fromDisk(Row row) {
    final key = row['key'];
    if (key is! String) return null;
    final candidates = [
      [row['value'], row['stamp']],
      if (key.startsWith('f/')) ...[
        [row['value'], 0],
        ['10000', 0],
      ],
    ];
    for (final candidate in candidates) {
      try {
        return _Rule.decode(key, candidate);
      } on FormatException {}
    }
    return null;
  }
}

extension Folders on Library {
  bool hasSetting(String key) => setting(key) != null;
  String? setting(String key) {
    final rows = _db.select('SELECT value FROM settings WHERE key=?', [key]);
    return rows.isEmpty ? null : rows.first['value'];
  }

  void setSetting(String key, String value) =>
      _db.execute('INSERT OR REPLACE INTO settings VALUES(?,?)', [key, value]);

  int _tick() =>
      _clock = max(DateTime.now().microsecondsSinceEpoch, _clock + 1);

  Directory _directory(String folder) {
    if (FileSystemEntity.isLinkSync(documents.path))
      throw const FileSystemException('文案库不可为链接。');
    if (folder.isEmpty) return documents;
    if (folder != '冲突备份') _checkPath(folder);
    var dir = documents;
    for (final name in folder.split('/')) {
      dir = _sub(dir, name);
    }
    return dir;
  }

  bool _present(String folder) {
    var dir = documents;
    for (final name in folder.split('/')) {
      dir = Directory(p.join(dir.path, name));
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) return false;
    }
    return true;
  }

  bool _isFolder(String path, {bool local = false}) {
    if (path.isEmpty) return true;
    if (local && (_legacy.contains(path) || path == '冲突备份')) return true;
    final r = _catalog['f/$path'];
    return r != null && (local || !r.retired);
  }

  Iterable<String> get _foldersToScan sync* {
    yield '';
    for (final r in _catalog.values) {
      if (r.folder && (!r.retired || _present(r.path))) yield r.path;
    }
    for (final path in {..._legacy, '冲突备份'}) {
      if (!_catalog.containsKey('f/$path') && _present(path)) yield path;
    }
  }

  void _openFolders() {
    _db.execute(
        'CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
    _db.execute(
        'CREATE TABLE IF NOT EXISTS catalog(key TEXT PRIMARY KEY,value TEXT NOT NULL,stamp INTEGER NOT NULL)');
    for (final row in _db.select('SELECT * FROM catalog')) {
      final r = _Rule.fromDisk(row);
      if (r == null) continue;
      _catalog[r.key] = r;
      _clock = max(_clock, r.stamp);
    }
    if (_catalog.isEmpty) {
      _commitRules([
        for (final (i, f) in Library.folders.indexed) _Rule('f/$f', '$i', 0),
        for (final platform in _platforms) _Rule('a/$platform', platform, 0),
      ]);
      // Legacy direct Markdown import location, hidden until populated.
      _directory('我的收藏');
    }
    refresh();
    if (!hasSetting('folders.migrated')) {
      // Migrate only platform-generated files in the old automatic categories.
      // An unchanged stamped document is renamed in place, never retranscribed.
      for (final doc in search()) {
        if (!const {'视频文案', '图文素材'}.contains(doc.folder) ||
            doc.field('灵感编号') != doc.id ||
            doc.field('来源').isEmpty) continue;
        final target = destinationFor(doc.field('平台'));
        if (target.isNotEmpty) _relocate(doc, target);
      }
      setSetting('folders.migrated', '1');
    }
    _settle();
  }

  List<String> _children(String parent) {
    final siblings = [
      for (final r in _catalog.values)
        if (r.folder && !r.retired && _parent(r.path) == parent) r
    ]..sort((a, b) {
        final delta = int.parse(a.value).compareTo(int.parse(b.value));
        return delta != 0 ? delta : a.key.compareTo(b.key);
      });
    return [for (final r in siblings) r.path];
  }

  /// A pre-order traversal, with '/' separating the parts of a nested name.
  List<String> get folderPaths {
    final paths = <String>[];
    void visit(String parent) {
      for (final path in _children(parent)) {
        paths.add(path);
        visit(path);
      }
    }

    visit('');
    return paths;
  }

  String _resolve(String path) {
    final seen = <String>{};
    while (path.isNotEmpty && seen.add(path)) {
      final r = _catalog['f/$path'];
      if (r == null) return '';
      if (!r.retired) return path;
      path = r.value.substring(1);
    }
    return '';
  }

  String _placement(String id, String suggested) =>
      _resolve(_catalog['d/$id']?.value ?? suggested);
  Map<String, String> get autoFolders => {
        for (final platform in _platforms)
          platform: _resolve(_catalog['a/$platform']?.value ?? '')
      };
  String destinationFor(String platform) =>
      autoFolders[_platform(platform)] ?? '';

  /// Folders the user manages. The platform archive folders are shown as
  /// sources instead, so they (and anything inside them) are left out here.
  List<String> get myFolders => [
        for (final path in folderPaths)
          if (!_platforms.contains(path.split('/').first)) path
      ];

  /// A source is a filter on the platform of a note, wherever it is filed.
  List<Document> fromSource(String source) => [
        for (final d in search())
          if (d.folder != '冲突备份' && _documentSource(d) == source) d
      ];

  /// Only non-default colors of existing folders.
  Map<String, String> get folderColors => {
        for (final r in _catalog.values)
          if (r.color && r.value.isNotEmpty && _isFolder(r.path))
            r.path: r.value
      };

  void setFolderColor(String folder, String color) {
    if (color == 'gray') color = '';
    if (folder.isEmpty || !_isFolder(folder))
      throw const FormatException('找不到要改色的文件夹。');
    if (color.isNotEmpty && !Library.folderColorNames.contains(color))
      throw const FormatException('请选择预设颜色。');
    if ((_catalog['c/$folder']?.value ?? '') != color) {
      _change({'c/$folder': color});
    }
  }

  void setAutoFolder(String platform, String folder) {
    final name = _platform(platform);
    if (!_platforms.contains(name) || !_isFolder(folder))
      throw const FormatException('请选择有效的平台和文件夹。');
    if (destinationFor(name) != folder) _change({'a/$name': folder});
  }

  void _unused(String path) {
    _checkPath(path);
    if (_catalog.values.any((r) =>
        r.folder && !r.retired && r.path.toLowerCase() == path.toLowerCase())) {
      throw const FormatException('已有同名文件夹，请换一个名称。');
    }
  }

  String createFolder(String name, {String parent = ''}) {
    if (!_isFolder(parent)) throw const FormatException('上级文件夹不存在。');
    name = name.trim();
    _checkName(name);
    final path = _join(parent, name);
    _unused(path);
    final order = _children(parent)
        .fold<int>(0, (n, f) => max(n, int.parse(_catalog['f/$f']!.value) + 1));
    _change({'f/$path': '$order'});
    return path;
  }

  void reorderFolder(String folder, int index) {
    final group = _children(_parent(folder));
    if (!group.remove(folder)) throw const FormatException('找不到要排序的文件夹。');
    group.insert(index.clamp(0, group.length), folder);
    _change({for (final (i, path) in group.indexed) 'f/$path': '$i'});
  }

  String renameFolder(String folder, String name) {
    name = name.trim();
    _checkName(name);
    final target = _join(_parent(folder), name);
    if (target != folder) _reparent(folder, target);
    return target;
  }

  void deleteFolder(String folder) => _reparent(folder, _parent(folder));

  void _reparent(String folder, String target) {
    if (folder.isEmpty || !_isFolder(folder))
      throw const FormatException('找不到要移动的文件夹。');
    final removing = target == _parent(folder);
    final changes = <String, String>{}, moves = <String, String>{};
    for (final path in folderPaths.where((f) => _below(f, folder))) {
      final dest = path == folder
          ? target
          : _join(target, path.substring(folder.length + 1));
      if (!removing || path != folder) {
        _unused(dest);
        changes['f/$dest'] = _catalog['f/$path']!.value;
      }
      changes['f/$path'] = '>$dest';
      moves[path] = dest;
      final color = _catalog['c/$path']?.value ?? '';
      if (color.isNotEmpty) {
        changes['c/$path'] = '';
        if (!removing || path != folder) changes['c/$dest'] = color;
      }
    }
    for (final r in _catalog.values) {
      if (!r.folder && !r.color && moves.containsKey(r.value)) {
        changes[r.key] = removing && r.key.startsWith('a/') && r.value == folder
            ? ''
            : moves[r.value]!;
      }
    }
    for (final row in _db.select('SELECT id,folder FROM pages')) {
      final next = moves[row['folder']];
      if (next != null) changes['d/${row['id']}'] = next;
    }
    _change(changes);
  }

  void moveDocuments(Iterable<String> ids, String folder) {
    if (!_isFolder(folder)) throw const FormatException('目标文件夹不存在。');
    final changes = <String, String>{};
    for (final id in ids.toSet()) {
      final doc = get(id);
      if (doc == null || doc.folder == '冲突备份') throw StateError('请选择已保存的文案。');
      changes['d/$id'] = folder;
    }
    _change(changes);
  }

  (File, String) _planMove(Document doc, String dest, [Set<String>? reserved]) {
    final old = File(doc.path);
    if (_digest(_text(old)) != doc.revision)
      throw StateError('文案已在其他应用中修改，请先刷新。');
    final stamped = doc.field('灵感编号') == doc.id ? doc.markdown : doc._syncText;
    final body = _atDepth(stamped, _depth(dest));
    if (_tooBig(body, _maxMd))
      throw const FormatException('移动后文件超过 1 MiB，请缩短路径。');
    return (_dest(dest, doc.title, doc.id, reserved), body);
  }

  void _relocate(Document doc, String dest) {
    if (dest == doc.folder) return;
    final old = File(doc.path);
    final (target, body) = _planMove(doc, dest);
    if (body == doc.markdown) {
      old.renameSync(target.path);
    } else {
      _atomic(target, body);
      target.setLastModifiedSync(doc.modified);
      old.deleteSync();
    }
    _index(target, dest, body, doc.id);
  }

  /// The catalog is the journal. Replaying placements after interruption
  /// only moves notes which are still at an outdated location.
  void _settle({List<String>? skipped, Set<String> requested = const {}}) {
    final imported = <String>[];
    for (final row in _db.select('SELECT DISTINCT folder FROM pages')) {
      final path = row['folder'] as String;
      if (_legacy.contains(path) && !_catalog.containsKey('f/$path'))
        imported.add(path);
    }
    if (imported.isNotEmpty) {
      _commitRules([for (final path in imported) _Rule('f/$path', '10000', 0)]);
    }
    for (final row in _db
        .select("SELECT id,folder,name FROM pages WHERE folder!='冲突备份'")) {
      final id = row['id'] as String, path = row['folder'] as String;
      final destination = _placement(id, path);
      if (destination == path) continue;
      try {
        final doc = get(id);
        if (doc != null) _relocate(doc, destination);
      } catch (error) {
        // A stale journal entry must not block unrelated moves or startup.
        if (requested.contains(id) ||
            (error is! FileSystemException &&
                error is! FormatException &&
                error is! StateError)) rethrow;
        skipped?.add(p.join(documents.path, path, row['name'] as String));
      }
    }
    final obsolete = _catalog.values
        .where((r) => r.retired)
        .map((r) => r.path)
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final path in obsolete) {
      if (!_present(path)) continue;
      // No recursive deletion. Files the app doesn't own always remain.
      try {
        final dir = _directory(path);
        if (dir.listSync(followLinks: false).isEmpty) dir.deleteSync();
      } on FileSystemException {/* A concurrent write or open directory. */}
    }
  }

  void _change(Map<String, String> updates) {
    final t = _tick();
    final rules = [
      for (final item in updates.entries)
        if (_catalog[item.key]?.value != item.value)
          _Rule(item.key, item.value, t)
    ];
    if (rules.isEmpty) return;
    // Journal only a batch that fits at the actual destination depth.
    final reserved = <String>{}, requested = <String>{};
    for (final rule in rules.where((r) => r.key.startsWith('d/'))) {
      final id = rule.key.substring(2);
      final doc = get(id);
      if (doc == null || doc.folder == rule.value) continue;
      _planMove(doc, rule.value, reserved);
      requested.add(id);
    }
    _commitRules(rules);
    _settle(requested: requested);
  }

  void _commitRules(List<_Rule> rules) {
    if (rules.isEmpty) return;
    for (final r in rules) {
      if (r.folder && !r.retired) _directory(r.path);
    }
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final r in rules) {
        _db.execute('INSERT OR REPLACE INTO catalog VALUES(?,?,?)',
            [r.key, r.value, r.stamp]);
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    for (final r in rules) {
      _catalog[r.key] = r;
      _clock = max(_clock, r.stamp);
    }
  }

  // Older peers reject unknown rule kinds, so colors travel separately.
  Json get _rules => {
        for (final r in _catalog.values)
          if (!r.color) r.key: [r.value, r.stamp]
      };
  Json get _colorRules => {
        for (final r in _catalog.values)
          if (r.color) r.path: [r.value, r.stamp]
      };

  void _mergeRules(Json other, [Object? colors]) {
    final incoming = [
      for (final e in other.entries)
        if (!e.key.startsWith('c/')) _Rule.decode(e.key, e.value),
      if (colors is Json)
        for (final e in colors.entries) _Rule.decode('c/${e.key}', e.value),
    ].where((r) => r.wins(_catalog[r.key])).toList();
    if (incoming.isEmpty) return;
    final merged = {..._catalog, for (final r in incoming) r.key: r};
    final aliases = <String, String>{};
    final active = merged.values.where((r) => r.folder && !r.retired).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    for (final r in active) {
      // A case collision can originate from two offline clients.
      final alias = aliases.putIfAbsent(r.path.toLowerCase(), () => r.path);
      final parent = merged['f/${_parent(r.path)}'];
      if (alias != r.path ||
          _parent(r.path).isNotEmpty && (parent == null || parent.retired)) {
        final target = alias != r.path ? alias : '';
        final rule = _Rule(r.key, '>$target', max(r.stamp, _tick()) + 1);
        incoming.add(rule);
        merged[r.key] = rule;
      }
    }
    _commitRules(incoming);
    _settle();
  }
}
