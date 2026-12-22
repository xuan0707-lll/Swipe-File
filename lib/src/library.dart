part of '../inspiration_core.dart';

String _safeTitle(String raw) {
  final s = raw
      .replaceAll(RegExp(r'[\x00-\x1F/\\:*?"<>|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  return s.isEmpty ? '未命名' : String.fromCharCodes(s.runes.take(56));
}

String _text(File f) {
  if (FileSystemEntity.typeSync(f.path, followLinks: false) !=
          FileSystemEntityType.file ||
      f.lengthSync() > _maxMd)
    throw const FileSystemException('文案不存在、超出大小限制或为符号链接。');
  return f.readAsStringSync();
}

void _atomic(File target, String value) {
  if (_tooBig(value, _maxMd)) throw const FormatException('这篇文案超过 1 MiB。');
  final temp = File('${target.path}.${_uuid()}.partial');
  try {
    temp.writeAsStringSync(value, flush: true);
    temp.renameSync(target.path);
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
}

Directory _sub(Directory root, String part) {
  final dir = Directory(p.join(root.path, part));
  if (FileSystemEntity.isLinkSync(dir.path))
    throw const FileSystemException('目录不可为符号链接。');
  return dir..createSync(recursive: true);
}

String? _header(String body, String field) {
  // Windows text editors may convert a stamped document to CRLF.
  if (body.startsWith('---\r\n')) body = body.replaceAll('\r\n', '\n');
  if (!body.startsWith('---\n')) return null;
  final end = body.indexOf('\n---\n', 4);
  if (end < 0) return null;
  final line = RegExp('^${RegExp.escape(field)}: (.+)\$', multiLine: true)
      .firstMatch(body.substring(4, end))
      ?.group(1);
  if (line == null) return null;
  try {
    return jsonDecode(line).toString();
  } on FormatException {
    return line;
  }
}

String _stamp(String body, String id, String title) {
  final s = body.replaceAll('\r\n', '\n');
  final end = s.indexOf('\n---\n', 4.clamp(0, s.length));
  final has = s.startsWith('---\n') && end >= 4;
  final lines = has
      ? s
          .substring(4, end)
          .split('\n')
          .where((s) => !s.startsWith('灵感编号:') && !s.startsWith('标题:'))
      : <String>[];
  final tail = has ? s.substring(end + 5) : '\n$s';
  return [
    '---',
    '灵感编号: ${jsonEncode(id)}',
    '标题: ${jsonEncode(title)}',
    ...lines,
    '---',
    tail
  ].join('\n');
}

// Use the same reading order when saving a finished job and when opening
// unedited placeholders from older computers. A display fallback must never
// change the file revision used for sync.
(String, String)? _captureTitle(String title, String markdown) {
  if (title.trim() != '未命名' || _header(markdown, '标题来源') != '待概括') {
    return null;
  }
  final parts = <String, String>{};
  final lines = markdown.replaceAll('\r\n', '\n');
  final headings = RegExp(r'^##[ \t]+(.+)$', multiLine: true)
      .allMatches(lines).toList();
  for (var i = 0; i < headings.length; i++) {
    final h = headings[i];
    final name = NoteFormat.canonical(h[1]!);
    if (name == null || parts.containsKey(name)) continue;
    final end = i + 1 == headings.length ? lines.length : headings[i + 1].start;
    parts[name] = lines.substring(h.end, end).trim();
  }
  for (final key in ['publish_title', 'caption', 'cover_title', 'transcript', 'recording', 'ocr']) {
    final source = NoteFormat.name(key);
    final text = parts[source];
    if (text == null || text.isEmpty) continue;
    final clean = text
        .replaceAll(RegExp(r'https?://\S+|www\.\S+', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'[#＃][^\s#＃]*'), ' ')
        .replaceAll(RegExp(r'[\x00-\x09\x0b-\x1f]+'), ' ');
    for (final line in clean.split(RegExp(r'[\n。！？!?；;]+'))) {
      final value = line.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (value == '未命名' || value == '无标题' || value == '未识别到文字' ||
          (key == 'ocr' && RegExp(r'^第\s*\d+\s*张$').hasMatch(value)) ||
          !RegExp(r'\p{L}|\p{N}', unicode: true).hasMatch(value)) continue;
      final split = RegExp(r'(?<=[\u3400-\u9fff])\s+(?=[\u3400-\u9fff]{3})')
          .firstMatch(value);
      if (split != null && split.start >= 5 && value.length - split.start >= 8) {
        return (String.fromCharCodes(value.substring(0, split.start).runes.take(36)), source);
      }
      var result = String.fromCharCodes(value.runes.take(36)).trimRight();
      if (result.length < value.length) {
        final stop = result.lastIndexOf(RegExp(r'[，,、 ]'));
        if (stop >= 8) result = result.substring(0, stop);
      }
      return (result, source);
    }
  }
  return null;
}

class Document {
  final String id, title, folder, markdown, path;
  final DateTime modified;
  final bool favorite;
  const Document(this.id, this.title, this.folder, this.markdown, this.path,
      this.modified, this.favorite);
  // Keep the on-disk revision for optimistic edits. A file created with
  // another editor has no app metadata, so stamp only its in-memory wire copy.
  String get revision => _digest(markdown);
  // A move only changes the number of ../ components of image links.
  // The wire form stays on one canonical level for old paired devices.
  String get _syncText => _atDepth(_stamp(markdown, id, title), 1);
  String get _syncRevision => _digest(_syncText);
  String get displayTitle => _captureTitle(title, markdown)?.$1 ?? title;
  String get text => plainCopy(markdown);
  String field(String name) => _header(markdown, name) ?? '';
  String get annotation {
    final text = markdown.replaceAll('\r\n', '\n');
    final label = RegExp(
            '^##[ \\t]+(?:${NoteFormat.pattern(['remark'])})[ \\t]*\$',
            multiLine: true)
        .firstMatch(text);
    if (label == null) return '';
    final tail = text.substring(label.end);
    final next = RegExp(r'^##[ \t]+', multiLine: true).firstMatch(tail);
    return tail.substring(0, next?.start).trim();
  }
}

/// Single writer per local library. Queue data, indexes and preferences never
/// leave the application support directory. Documents are independent .md files.
class Library {
  static String guideId(String seedKey) => _digest('guide-v1/$seedKey');

  final Directory root, documents;
  final Database _db;
  final bool desktop;
  // Document keys only live for the duration of a worker. Jobs stay durable,
  // so reopening the desktop cannot strand a half-finished 'running' job.
  final _processingKeys = <String>{};
  final _verifiedImages = <String, FileStat>{};
  final _imageUploads = <String, _ImageBuffer>{};
  static const folders = ['使用指南', '小红书', '哔哩哔哩', '抖音', '公众号'];
  static const sources = ['抖音', '小红书', '哔哩哔哩', '公众号'];
  // 'gray' is the default and is stored as no color.
  static const folderColorNames = [
    'gray',
    'red',
    'orange',
    'yellow',
    'green',
    'blue',
    'purple',
    'pink'
  ];
  final _catalog = <String, _Rule>{};
  int _clock = 0;
  Library._(this.root, this.documents, this._db, this.desktop);
  factory Library.open(Directory root,
      {required bool desktop, Directory? documentParent}) {
    if (FileSystemEntity.isLinkSync(root.path))
      throw const FileSystemException('不能将链接作为库目录。');
    root.createSync(recursive: true);
    final marker = File(p.join(root.path, '.inspiration-next'));
    final role = desktop ? 'desktop-v1' : 'mobile-v1';
    if (!marker.existsSync() && root.listSync().isEmpty) {
      marker.createSync(exclusive: true);
      marker.writeAsStringSync(role, flush: true);
    }
    if (!marker.existsSync() || _text(marker) != role)
      throw const FileSystemException('请指定新版独立空目录，无法使用旧版或其他应用的文件夹。');
    final docs = _sub(documentParent ?? root, '文案库');
    final dbPath = p.join(root.path, 'state.sqlite');
    if (FileSystemEntity.isLinkSync(dbPath))
      throw const FileSystemException('索引文件不可为链接。');
    final db = sqlite3.open(dbPath);
    db.execute('PRAGMA busy_timeout=4000');
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('''CREATE TABLE IF NOT EXISTS jobs(
      id TEXT PRIMARY KEY, doc TEXT NOT NULL, payload TEXT NOT NULL,
      phase TEXT NOT NULL, error TEXT DEFAULT '', tries INTEGER DEFAULT 0,
      next INTEGER DEFAULT 0, stamp TEXT NOT NULL)''');
    db.execute('''CREATE TABLE IF NOT EXISTS pages(
      id TEXT PRIMARY KEY, folder TEXT, name TEXT, title TEXT, body TEXT, modified INTEGER)''');
    db.execute('CREATE TABLE IF NOT EXISTS stars(id TEXT PRIMARY KEY)');
    db.execute('CREATE TABLE IF NOT EXISTS discarded(id TEXT PRIMARY KEY)');
    db.execute(
        'CREATE TABLE IF NOT EXISTS bases(id TEXT PRIMARY KEY, revision TEXT NOT NULL)');
    final lib = Library._(root, docs, db, desktop);
    lib._openAnalysis();
    lib._openFolders();
    return lib;
  }
  void close() => _db.dispose();
  File _file(String folder, String name) {
    if (!_isFolder(folder, local: true) ||
        name != p.basename(name) ||
        !name.endsWith('.md')) throw const FormatException('文件路径无效。');
    return File(p.join(_directory(folder).path, name));
  }

  String _stem(String title) {
    final name = _safeTitle(title);
    return _device.hasMatch(name) || name.startsWith('.') ? '_$name' : name;
  }

  File _dest(String folder, String title, String id, [Set<String>? reserved]) {
    bool taken(File f) =>
        FileSystemEntity.typeSync(f.path, followLinks: false) !=
            FileSystemEntityType.notFound ||
        reserved?.contains(f.path.toLowerCase()) == true;
    // A rename plans a new folder before it exists in the committed catalog.
    // Never create the destination as a side effect of planning.
    File candidate(String name) {
      if (reserved == null || _isFolder(folder, local: true))
        return _file(folder, name);
      _checkPath(folder);
      if (name != p.basename(name)) throw const FormatException('文件路径无效。');
      return File(p.joinAll([documents.path, ...folder.split('/'), name]));
    }

    final name = _stem(title);
    var file = candidate('$name.md');
    if (taken(file)) {
      file = candidate('$name [${id.substring(0, 8)}].md');
      if (taken(file)) throw const FileSystemException('同名文件已存在。');
    }
    reserved?.add(file.path.toLowerCase());
    return file;
  }

  void _index(File file, String folder, String text, String id) {
    final name = p.basename(file.path);
    final header = _header(text, '标题')?.trim() ?? '';
    final fallback = p.basenameWithoutExtension(name).trim();
    final title = header.isNotEmpty && !_tooBig(header, 1024)
        ? header
        : (fallback.isEmpty ? '未命名' : fallback);
    // Even if the original fits, a headerless import can exceed the wire
    // limit after stamping. Let refresh report it rather than stalling sync.
    if (text.contains('\u0000') ||
        title.contains('\u0000') ||
        _tooBig(_atDepth(_stamp(text, id, title), 1), _maxMd)) {
      throw const FormatException('文案包含无效字符或补齐文件头后超过 1 MiB。');
    }
    _db.execute('INSERT OR REPLACE INTO pages VALUES(?,?,?,?,?,?)', [
      id,
      folder,
      name,
      title,
      text,
      file.lastModifiedSync().millisecondsSinceEpoch
    ]);
  }

  /// Also picks up edits from a plain text editor, without writing back.
  List<String> refresh() {
    final skipped = <String>[], seen = <String>{};
    // A moved plain file now carries its old path-derived ID in the header.
    // Give a new import at the vacated path its own stable ID, whichever file
    // is scanned first. Keep this mapping even if the moved note is deleted.
    final plain = <String, String>{};
    String availableId(String key, String id) {
      if (!seen.contains(id)) return id;
      do {
        id = _digest('import/$id');
      } while (seen.contains(id));
      setSetting(key, id);
      return id;
    }

    _db.execute('BEGIN IMMEDIATE');
    try {
      _db.execute('DELETE FROM pages');
      for (final folder in _foldersToScan) {
        final List<FileSystemEntity> files;
        try {
          files = _directory(folder).listSync(followLinks: false);
        } on FileSystemException {
          skipped.add(p.join(documents.path, folder));
          continue;
        }
        for (final f in files.whereType<File>()) {
          if (!f.path.endsWith('.md')) continue;
          try {
            final text = _text(f);
            final meta = _header(text, '灵感编号');
            final String id;
            String? plainKey;
            if (meta != null && _validKey.hasMatch(meta)) {
              id = meta;
              if (seen.contains(id)) {
                final key = plain.remove(id);
                if (key == null) {
                  skipped.add(f.path);
                  continue;
                }
                final replacement = availableId(key, id);
                _db.execute(
                    'UPDATE pages SET id=? WHERE id=?', [replacement, id]);
                plain[replacement] = key;
                seen.add(replacement);
                seen.remove(id);
              }
            } else {
              final original = _digest('$folder/${p.basename(f.path)}');
              final key = 'plain.id.$original';
              final prior = setting(key);
              id = availableId(
                  key,
                  prior != null && _validKey.hasMatch(prior)
                      ? prior
                      : original);
              plainKey = key;
            }
            _index(f, folder, text, id);
            if (plainKey != null) plain[id] = plainKey;
            seen.add(id);
          } on FileSystemException {
            skipped.add(f.path);
          } on FormatException {
            skipped.add(f.path);
          }
        }
      }
      // A file moved back by the user re-enters the normal sync flow.
      _db.execute('DELETE FROM discarded WHERE id IN (SELECT id FROM pages)');
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    if (hasSetting('folders.migrated')) _settle(skipped: skipped);
    return skipped;
  }

  Document _parse(Row row) {
    final f = _file(row['folder'], row['name']);
    return Document(row['id'], row['title'], row['folder'], row['body'], f.path,
        DateTime.fromMillisecondsSinceEpoch(row['modified']), row['star'] == 1);
  }

  static const _query =
      'SELECT p.*, EXISTS(SELECT 1 FROM stars WHERE id=p.id) AS star FROM pages p';
  List<Document> search([String term = '']) => _db
      .select(
          '$_query WHERE instr(lower(title),lower(?))>0 OR instr(lower(body),lower(?))>0 ORDER BY modified DESC,id',
          [term, term])
      .map(_parse)
      .toList();
  Document? get(String id) {
    final rows = _db.select('$_query WHERE id=?', [id]);
    return rows.isEmpty ? null : _parse(rows.first);
  }

  void setStar(String id, bool star) => _db.execute(
      star
          ? 'INSERT OR IGNORE INTO stars VALUES(?)'
          : 'DELETE FROM stars WHERE id=?',
      [id]);

  /// Retain the original Markdown outside the synced tree. Mirroring its
  /// directory depth keeps relative references valid in the trash and after
  /// moving the file back. Shared images stay in the live library.
  String deleteDocument(String id, String revision) =>
      deleteDocuments({id: revision})[id]!;

  /// Plan and validate the entire selection before moving the first file.
  Map<String, String> deleteDocuments(Map<String, String> revisions) {
    if (revisions.isEmpty) return {};
    final moves = <(File, String)>[];
    final attachments = <String, File>{};
    final destinations = {
      for (final item in revisions.entries)
        item.key: _prepareTrash(item.key, item.value, moves, attachments),
    };
    final temps = <File>[];
    try {
      final copies = <(File, String)>[];
      for (final entry in attachments.entries) {
        final name = entry.key;
        final folder = _sub(_sub(documents.parent, '回收站'), '附件');
        final backup = File(p.join(folder.path, name));
        final type = FileSystemEntity.typeSync(backup.path, followLinks: false);
        if (type == FileSystemEntityType.file) {
          if (backup.lengthSync() == entry.value.lengthSync() &&
              sha256.convert(backup.readAsBytesSync()).toString() ==
                  name.split('.').first) continue;
          copies.add((backup, '${backup.path}.damaged-${_uuid()}'));
        } else if (type != FileSystemEntityType.notFound) {
          throw const FileSystemException('回收站附件位置被占用。');
        }
        final temp = File(p.join(folder.path, '.${_uuid()}.part'))
          ..createSync(exclusive: true);
        temps.add(temp);
        temp.writeAsBytesSync(entry.value.readAsBytesSync(), flush: true);
        if (_imageKey(temp.readAsBytesSync()) != name)
          throw const FileSystemException('附件校验失败。');
        copies.add((temp, backup.path));
      }
      _moveToTrash([...copies, ...moves], () {
        for (final id in revisions.keys) {
          _rememberTrash(destinations[id]!, id, revisions[id]!);
          _db.execute('DELETE FROM pages WHERE id=?', [id]);
          _db.execute('DELETE FROM stars WHERE id=?', [id]);
          _db.execute('DELETE FROM analysis_queue WHERE id=?', [id]);
          _db.execute("UPDATE jobs SET phase='discarded' WHERE doc=?", [id]);
          _discard(id);
        }
      });
    } finally {
      for (final file in temps) {
        try {
          if (file.existsSync()) file.deleteSync();
        } on FileSystemException {}
      }
    }
    return destinations;
  }

  String _prepareTrash(String id, String revision, List<(File, String)> moves,
      Map<String, File> attachments) {
    final doc = get(id);
    if (doc == null || doc.revision != revision) {
      throw StateError('文案已更新或删除，请刷新后再试。');
    }
    final file = File(doc.path);
    final trash = _sub(documents.parent, '回收站');
    var folder = trash;
    if (doc.folder.isNotEmpty) {
      for (final name in doc.folder.split('/')) {
        folder = _sub(folder, name);
      }
    }
    for (final name in _imageNames(doc.markdown).toSet()) {
      final source = imageFile('$_imagePrefix$name');
      if (source != null) attachments[name] = source;
    }
    final dest = _unusedTrashPath(folder, p.basename(file.path));
    if (!desktop) {
      for (final row in _db.select(
          "SELECT * FROM jobs WHERE doc=? AND phase!='discarded'", [id])) {
        _collectInbox(row, moves);
      }
    }
    if (_digest(_text(file)) != revision) {
      throw StateError('原文已在其他应用修改，请先刷新。');
    }
    moves.add((file, dest));
    return dest;
  }

  void _moveToTrash(List<(File, String)> moves, void Function() update) {
    final moved = <(File, String)>[];
    _db.execute('BEGIN IMMEDIATE');
    try {
      update();
      for (final (source, dest) in moves) {
        if (FileSystemEntity.typeSync(dest, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const FileSystemException('回收站已有同名文件，请重试。');
        }
        moved.add((source.renameSync(dest), source.path));
      }
      _db.execute('COMMIT');
    } catch (_) {
      for (final (backup, original) in moved.reversed) {
        try {
          if (FileSystemEntity.typeSync(original, followLinks: false) ==
              FileSystemEntityType.notFound) backup.renameSync(original);
        } on FileSystemException {
          // Keep the archived copy if the original location is now locked.
        }
      }
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  String _unusedTrashPath(Directory dir, String name) {
    final target = p.join(dir.path, name);
    if (FileSystemEntity.typeSync(target, followLinks: false) ==
        FileSystemEntityType.notFound) return target;
    final stem = String.fromCharCodes(
        _stem(p.basenameWithoutExtension(name)).runes.take(42));
    return p.join(dir.path, '$stem [${_uuid()}]${p.extension(name)}');
  }

  // Never send these IDs to a peer. A local delete must neither propagate
  // nor silently reverse itself the next time the paired library connects.
  void _discard(String id) =>
      _db.execute('INSERT OR IGNORE INTO discarded VALUES(?)', [id]);
  bool _discarded(String id) =>
      _db.select('SELECT 1 FROM discarded WHERE id=?', [id]).isNotEmpty;

  String create(String title, String body,
      {String folder = '', String? seedKey}) {
    final id = seedKey == null ? _digest(_uuid()) : guideId(seedKey);
    if (seedKey != null && get(id) != null) return id;
    // An existing note may use its entire 1 MiB allowance. The conflict
    // folder already identifies the copy, so drop only the decorative suffix.
    const suffix = '（本机冲突）';
    if (folder == '冲突备份' &&
        title.endsWith(suffix) &&
        _tooBig(_atDepth(_stamp(body, id, title), 1), _maxMd)) {
      final original = _header(body, '标题')?.trim() ?? '';
      title = original.isNotEmpty && !_tooBig(original, 1024)
          ? original
          : title.substring(0, title.length - suffix.length);
    }
    final doc = _store(id, title, folder, body, null);
    // On first pairing a guide may already have been edited on one side.
    // Its factory revision is the shared ancestor even before first sync.
    if (seedKey != null) setSetting('guide.base.$id', doc._syncRevision);
    return doc.id;
  }

  /// Never recreate a deleted guide or replace someone's customized copy.
  void refreshGuide(String seedKey, String title, String body) {
    final id = guideId(seedKey);
    final old = get(id);
    if (old == null ||
        old.folder != '使用指南' ||
        old._syncRevision != setting('guide.base.$id')) return;
    if (old.title == title &&
        old.markdown == _atDepth(_stamp(body, id, title), _depth(old.folder)))
      return;
    final file = File(old.path);
    if (!file.existsSync() || _digest(_text(file)) != old.revision) return;
    final saved = edit(id, old.revision, title, body);
    setSetting('guide.base.$id', saved._syncRevision);
    final updated = File(saved.path);
    updated.setLastModifiedSync(old.modified);
    _index(updated, saved.folder, saved.markdown, id);
  }

  Document edit(String id, String revision, String title, String markdown) {
    final old = get(id);
    if (old == null) throw StateError('文案已移动或删除，请刷新。');
    return _store(id, title, old.folder, markdown, revision);
  }

  Document _store(
      String id, String title, String folder, String body, String? expected) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(id) ||
        !_isFolder(folder, local: true) ||
        title.trim().isEmpty ||
        title.contains('\u0000') ||
        body.contains('\u0000') ||
        _tooBig(title, 1024)) throw const FormatException('文案信息无效。');
    final old = get(id);
    if (old?.revision != expected) throw StateError('有更新的版本，请刷新后再保存。');
    final text =
        _atDepth(_stamp(body, id, title.trim()), _depth(old?.folder ?? folder));
    if (_tooBig(_atDepth(text, 1), _maxMd)) {
      throw const FormatException('这篇文案超过 1 MiB。');
    }
    final target = old == null
        ? _dest(folder, title, id)
        : _file(old.folder, p.basename(old.path));
    if (old != null && _digest(_text(target)) != expected)
      throw StateError('原文已在其他应用修改，请先刷新。');
    File? renamed;
    if (old != null &&
        old.title != title.trim() &&
        _stem(old.title).toLowerCase() != _stem(title).toLowerCase()) {
      final oldName = p.basenameWithoutExtension(old.path);
      final stem = _stem(old.title);
      // Preserve the name chosen by an external Markdown editor.
      if (oldName == stem || oldName == '$stem [${id.substring(0, 8)}]') {
        renamed = _dest(old.folder, title, id);
      }
    }
    _atomic(target, text);
    var saved = target;
    if (renamed != null &&
        FileSystemEntity.typeSync(renamed.path, followLinks: false) ==
            FileSystemEntityType.notFound) {
      try {
        saved = target.renameSync(renamed.path);
      } on FileSystemException {
        // Some desktop editors temporarily hold a lock. The new body and
        // title are already durable at the original name.
      }
    }
    _index(saved, old?.folder ?? folder, text, id);
    return get(id)!;
  }

  List<Json> get pending => _db
          .select(
              "SELECT * FROM jobs WHERE phase NOT IN ('ready','discarded') ORDER BY stamp DESC")
          .map((r) => Map<String, dynamic>.from(r))
          .where((row) {
        // Retain the original damaged record for recovery. No single row
        // may prevent loading the app, importing links or syncing its peers.
        try {
          final item = Capture.fromJson(jsonDecode(row['payload'] as String));
          if (item.id != row['id'] ||
              item.key != row['doc'] ||
              row['phase'] is! String) return false;
          if (row['tries'] is! int) row['tries'] = 0;
          if (row['next'] is! int) row['next'] = 0;
          if (row['error'] is! String) row['error'] = '';
          return true;
        } on FormatException {
          return false;
        } on TypeError {
          return false;
        }
      }).toList();
  String? phase(String id) => _job(id)?['phase'];
  Row? _job(String id) {
    final rows = _db.select('SELECT * FROM jobs WHERE id=?', [id]);
    return rows.isEmpty ? null : rows.first;
  }

  /// The phone also has a native shortcut which can submit files without
  /// launching Dart. Move only an exact match out of its outbox. Keep the
  /// durable receipt so a replay of the same UUID cannot requeue this job.
  void _collectInbox(Row row, List<(File, String)> moves) {
    if (desktop) return;
    final id = row['id'] as String;
    if (!_idPattern.hasMatch(id)) throw const FormatException('收藏编号无效。');
    final inbox = Directory(p.join(root.parent.path, 'Inbox'));
    if (!inbox.existsSync() || FileSystemEntity.isLinkSync(inbox.path)) return;
    final source = File(p.join(inbox.path, '$id.json'));
    if (!source.existsSync()) return;
    final capture = Capture.fromJson(jsonDecode(_text(source)));
    if (jsonEncode(capture.toJson()) != row['payload']) {
      throw StateError('收藏内容已变化，请先刷新。');
    }
    final folder = _sub(_sub(documents.parent, '回收站'), '待处理');
    moves.add((source, _unusedTrashPath(folder, '$id.json')));
  }

  void deletePending(String id) {
    if (clearPending({id}).isEmpty) {
      throw StateError('任务已完成或删除，请刷新后再试。');
    }
  }

  /// Only clear UUIDs shown in the confirmation, never a fresh snapshot
  /// of the queue. A task may finish or arrive while the dialog is open.
  Set<String> clearPending(Set<String> confirmedIds) {
    final removed = <String>{}, keys = <String>{};
    final moves = <(File, String)>[];
    for (final id in confirmedIds) {
      final row = _job(id);
      if (row == null || const {'ready', 'discarded'}.contains(row['phase'])) {
        continue;
      }
      _collectInbox(row, moves);
      removed.add(id);
      keys.add(row['doc'] as String);
    }
    if (removed.isEmpty) return removed;
    _moveToTrash(moves, () {
      for (final id in removed) {
        _db.execute("UPDATE jobs SET phase='discarded' WHERE id=?", [id]);
      }
      for (final row in _db.select(
          "SELECT doc FROM jobs WHERE phase NOT IN ('ready','discarded')")) {
        keys.remove(row['doc']);
      }
      for (final key in keys) {
        if (get(key) == null) _discard(key);
      }
    });
    return removed;
  }

  String enqueue(Capture item) {
    final data = jsonEncode(item.toJson());
    final prior = _job(item.id);
    if (prior != null) {
      if (prior['payload'] != data) throw const FormatException('该编号已关联其他链接。');
      return prior['doc'];
    }
    _db.execute(
        'INSERT INTO jobs(id,doc,payload,phase,stamp) VALUES(?,?,?,?,?)', [
      item.id,
      item.key,
      data,
      desktop ? 'queued' : 'local',
      item.createdAt
    ]);
    // Only a new UUID represents an intentional new capture. Old receipts
    // above are kept so replaying an existing inbox file cannot undo delete.
    _db.execute('DELETE FROM discarded WHERE id=?', [item.key]);
    return item.key;
  }

  Directory get _nativeInbox => Directory(p.join(root.parent.path, 'Inbox'));

  // Shortcut receipts are scoped to the paired computer. Once the body is
  // confirmed locally, retain the exact native bytes outside its retry scan.
  // A fresh private directory prevents replacing even an older identical copy.
  void _archiveReady(File file, Row row) {
    final id = row['id'];
    if (desktop ||
        row['phase'] != 'ready' ||
        id is! String ||
        !_idPattern.hasMatch(id) ||
        !p.equals(file.absolute.path,
            p.join(_nativeInbox.absolute.path, '$id.json')) ||
        FileSystemEntity.isLinkSync(root.parent.path) ||
        FileSystemEntity.isLinkSync(_nativeInbox.path)) return;
    final raw = _text(file);
    final json = jsonDecode(raw);
    if (json is! Json) throw const FormatException();
    final item = Capture.fromJson(json);
    if (item.id != id ||
        item.key != row['doc'] ||
        json.length != item.toJson().length ||
        jsonEncode(item.toJson()) != row['payload']) {
      throw const FormatException('原始收藏与本机记录不符。');
    }
    final archive = _sub(root.parent, 'InboxCompleted');
    final slot = archive.createTempSync('entry-');
    try {
      final target = p.join(slot.path, '$id.json');
      if (FileSystemEntity.isLinkSync(archive.path) ||
          FileSystemEntity.isLinkSync(slot.path) ||
          FileSystemEntity.isLinkSync(_nativeInbox.path) ||
          FileSystemEntity.typeSync(target, followLinks: false) !=
              FileSystemEntityType.notFound ||
          _text(file) != raw) {
        throw const FileSystemException('收藏文件已变化。');
      }
      file.renameSync(target);
    } on FileSystemException {
      try {
        slot.deleteSync();
      } on FileSystemException {}
      rethrow;
    }
  }

  /// Retry interrupted archive moves before enabling a different native peer.
  /// Ignore unrelated malformed entries, but never switch peers while a valid
  /// completed entry is still in the sender's queue due to a storage failure.
  void archiveCompletedInbox({bool beforePairing = false}) {
    final inbox = _nativeInbox;
    if (desktop ||
        !inbox.existsSync() ||
        FileSystemEntity.isLinkSync(inbox.path)) return;
    try {
      for (final file in inbox.listSync(followLinks: false).whereType<File>()) {
        final id = p.basenameWithoutExtension(file.path);
        if (!_idPattern.hasMatch(id) || !file.path.endsWith('.json')) continue;
        final row = _job(id);
        if (row == null || row['phase'] != 'ready') continue;
        try {
          _archiveReady(file, row);
        } on FormatException {
          continue;
        } on FileSystemException {
          if (beforePairing && file.existsSync()) rethrow;
        }
      }
    } on FileSystemException {
      if (beforePairing) throw StateError('已完成的收藏暂时无法归档，请检查手机存储空间后重新配对。');
    }
  }

  /// Only this phone's own outbox is eligible for archival. External
  /// directories passed in for import are always read-only.
  ({int added, List<String> skipped}) importInbox(Directory inbox) {
    int count = 0;
    final skipped = <String>[];
    if (inbox.existsSync() && !FileSystemEntity.isLinkSync(inbox.path)) {
      for (final file in inbox.listSync(followLinks: false).whereType<File>()) {
        if (!file.path.endsWith('.json')) continue;
        try {
          final json = jsonDecode(_text(file));
          if (json is! Json) throw const FormatException();
          final item = Capture.fromJson(json);
          if (p.basename(file.path) != '${item.id}.json')
            throw const FormatException();
          final prior = _job(item.id);
          enqueue(item);
          if (prior == null) {
            count++;
          } else if (prior['phase'] == 'ready') {
            _archiveReady(file, prior);
          }
        } on FormatException {
          skipped.add(file.path);
        } on FileSystemException {
          skipped.add(file.path);
        }
      }
    }
    return (added: count, skipped: skipped);
  }

  void retry(String id) {
    // On a phone, tries counts confirmed submissions. Preserve it so this
    // explicit retry survives a restart and remains distinct from a new link.
    if (!desktop) {
      _db.execute(
          "UPDATE jobs SET phase='local', error='', next=0, tries=max(1,tries) WHERE id=? AND phase='retry'",
          [id]);
      return;
    }
    _db.execute(
        "UPDATE jobs SET phase='queued', error='', next=0, tries=0 WHERE id=? AND phase NOT IN ('ready','discarded')",
        [id]);
  }
}
