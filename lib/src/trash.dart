part of '../inspiration_core.dart';

/// Restore only a snapshot issued by this library, never a caller-supplied path.
final class TrashedDocument {
  final Library _owner;
  final String _name, _revision, id, title, folder;
  final DateTime modified;
  TrashedDocument._(this._owner, this._name, this._revision, this.id,
      this.title, this.folder, this.modified);
}

extension Trash on Library {
  Directory get _trash => Directory(p.join(documents.parent.path, '回收站'));

  bool _regularDirectory(Directory dir) =>
      FileSystemEntity.typeSync(dir.path, followLinks: false) ==
      FileSystemEntityType.directory;

  String _trashKey(String path) =>
      'trash.${_digest(p.relative(path, from: _trash.path))}';

  void _rememberTrash(String destination, String id, String revision) =>
      setSetting(_trashKey(destination), '$id.$revision');

  File _trashFile(String folder, String name) {
    if (folder != '冲突备份') _checkPath(folder);
    if (name != p.basename(name) ||
        !name.endsWith('.md') ||
        name.contains('\\') ||
        name.contains(':')) {
      throw const FormatException('回收站文件名无效。');
    }
    var dir = _trash;
    if (!_regularDirectory(documents.parent) || !_regularDirectory(dir)) {
      throw const FileSystemException('无法访问回收站。');
    }
    if (folder.isNotEmpty) {
      for (final part in folder.split('/')) {
        dir = Directory(p.join(dir.path, part));
        if (!_regularDirectory(dir))
          throw const FileSystemException('回收站目录已变更。');
      }
    }
    return File(p.join(dir.path, name));
  }

  List<TrashedDocument> get trashedDocuments {
    final result = <TrashedDocument>[];
    if (!_regularDirectory(documents.parent) || !_regularDirectory(_trash))
      return result;
    void visit(Directory dir, String folder) {
      final files = dir.listSync(followLinks: false);
      for (final file in files) {
        final name = p.basename(file.path);
        try {
          if (file is Directory) {
            final next = _join(folder, name);
            if (next != '冲突备份') _checkPath(next);
            visit(file, next);
          } else if (file is File && name.endsWith('.md')) {
            final source = _trashFile(folder, name);
            final body = _text(source);
            if (body.contains('\u0000')) continue;
            final revision = _digest(body);
            final saved = setting(_trashKey(source.path));
            final original = _digest('$folder/$name');
            final id = saved?.split('.').first ??
                _header(body, '灵感编号') ??
                setting('plain.id.$original') ??
                original;
            if (!_validKey.hasMatch(id)) continue;
            // Older releases kept only the deletion marker and file.
            if (saved != null ? saved != '$id.$revision' : !_discarded(id)) {
              continue;
            }
            final title = _header(body, '标题')?.trim() ?? '';
            result.add(TrashedDocument._(
                this,
                name,
                revision,
                id,
                title.isEmpty || _tooBig(title, 1024)
                    ? p.basenameWithoutExtension(name)
                    : title,
                folder,
                source.lastModifiedSync()));
          }
        } on FormatException {
          continue;
        } on FileSystemException {
          continue;
        }
      }
    }

    visit(_trash, '');
    return result..sort((a, b) => b.modified.compareTo(a.modified));
  }

  Document restoreDocument(TrashedDocument item) {
    if (!identical(item._owner, this)) throw StateError('请重新打开本机回收站。');
    final source = _trashFile(item.folder, item._name);
    final body = _text(source);
    if (_digest(body) != item._revision) throw StateError('文件已变更，请重新打开回收站。');
    if (!_regularDirectory(documents)) throw StateError('文案库目录不可用。');
    refresh();
    final id = get(item.id) == null ? item.id : _digest(_uuid());
    final folder =
        _isFolder(item.folder) || item.folder == '冲突备份' ? item.folder : '';
    final plain = !_validKey.hasMatch(_header(body, '灵感编号') ?? '');
    // Only the ID line needs to change in a copy. Preserve line endings
    // and any unrecognised metadata in files edited outside the app.
    final original = plain || id == item.id
        ? body
        : body.replaceFirst(RegExp(r'^灵感编号: [^\r\n]+', multiLine: true),
            '灵感编号: ${jsonEncode(id)}');
    final text = _depth(folder) == _depth(item.folder)
        ? original
        : _atDepth(original, _depth(folder));
    if (_tooBig(text, _maxMd)) throw StateError('文案超过 1 MiB，原件已保留。');
    for (final name in _imageNames(body).toSet()) {
      if (imageFile('$_imagePrefix$name') != null) continue;
      final dir = Directory(p.join(_trash.path, '附件'));
      final backup = File(p.join(dir.path, name));
      if (!_regularDirectory(dir) ||
          FileSystemEntity.typeSync(backup.path, followLinks: false) !=
              FileSystemEntityType.file ||
          backup.lengthSync() > _maxImage) {
        throw StateError('附件缺失，原件已保留在回收站。');
      }
      _saveImage(backup.readAsBytesSync(), expected: name);
    }
    final dir = _directory(folder);
    final target = File(_unusedTrashPath(dir, item._name));
    // Reserve an unused filename exclusively. The archive remains complete
    // until the new document and its index have both been verified.
    target.createSync(exclusive: true);
    try {
      target.writeAsStringSync(text, flush: true);
      if (_text(target) != text) throw StateError('保存失败，原件已保留。');
      _db.execute('BEGIN IMMEDIATE');
      try {
        if (plain) {
          final pathKey = _digest('$folder/${p.basename(target.path)}');
          setSetting('plain.id.$pathKey', id);
        }
        _index(target, folder, text, id);
        _db.execute('DELETE FROM discarded WHERE id=?', [id]);
        _db.execute('COMMIT');
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
    } catch (_) {
      if (target.existsSync()) target.deleteSync();
      rethrow;
    }
    if (_digest(_text(_trashFile(item.folder, item._name))) == item._revision) {
      source.deleteSync();
      _db.execute('DELETE FROM settings WHERE key=?', [_trashKey(source.path)]);
    }
    return get(id)!;
  }
}
