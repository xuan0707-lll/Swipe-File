import 'dart:convert';
import 'dart:io';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void check(bool ok, String msg) {
  if (!ok) throw StateError(msg);
  print('PASS $msg');
}

void refuses(void Function() run) {
  try {
    run();
  } catch (_) {
    return;
  }
  throw StateError('应拒绝恢复');
}

void main() {
  final temp = Directory.systemTemp.createTempSync('trash-local-');
  final lib =
      Library.open(Directory(p.join(temp.path, 'mobile')), desktop: false);
  File discard(String id) =>
      File(lib.deleteDocument(id, lib.get(id)!.revision));
  try {
    final folder = lib.createFolder('旧分类');
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    final image = lib.storeImage(png, folder: folder);
    final id = lib.create('旧文案', '内容\n\n![封面]($image)', folder: folder);
    final file = discard(id);
    final trash = file.parent.parent;
    final external = File(p.join(temp.path, '外部.md'))
      ..writeAsStringSync('外部内容');
    final live = lib.get(lib.create('现有文案', '仍在使用'))!;
    File(live.path).copySync(p.join(trash.path, '外部副本.md'));
    File(p.join(trash.path, '陌生.md')).writeAsStringSync('无记录');
    File(p.join(trash.path, '任务.json')).writeAsStringSync('{}');
    if (!Platform.isWindows) {
      Link(p.join(trash.path, '文件.md')).createSync(external.path);
      Link(p.join(trash.path, '目录')).createSync(temp.path);
    }
    final item = lib.trashedDocuments.single;
    check(item.id == id, '仅列出本库删除的文案');
    lib.deleteFolder(folder);
    lib.imageFile(image)!.deleteSync();
    final backup = File(p.join(trash.path, '附件', p.basename(image)));
    backup.writeAsStringSync('损坏图片');
    refuses(() => lib.restoreDocument(item));
    check(file.existsSync() && lib.get(id) == null, '附件校验失败保留原件');
    backup.writeAsBytesSync(png);
    final other = lib.create('旧文案', '同名新文案');
    final doc = lib.restoreDocument(item);
    lib.refresh();
    check(
        doc.id == id &&
            doc.folder.isEmpty &&
            doc.markdown.contains('](附件/') &&
            lib.get(other)!.text == '同名新文案' &&
            lib.imageFile(image) != null &&
            !file.existsSync(),
        '原文件夹已删时恢复到根目录，保留同名文件并补回附件');
    final archive = discard(id);
    final copy = lib.trashedDocuments.single;
    archive.copySync(doc.path);
    lib.refresh();
    final restored = lib.restoreDocument(copy);
    lib.refresh();
    check(
        restored.id != id &&
            lib.get(id) != null &&
            lib.get(restored.id) != null,
        '同编号恢复为独立副本');
    final plain = File(p.join(lib.documents.path, '外部导入.md'))
      ..writeAsStringSync('第一行\r\n第二行');
    lib.refresh();
    final imported = lib.search('第二行').single;
    discard(imported.id);
    final plainEntry = lib.trashedDocuments.single;
    lib.restoreDocument(plainEntry);
    lib.refresh();
    check(
        plain.readAsStringSync() == '第一行\r\n第二行' &&
            lib.get(imported.id) != null,
        '纯 Markdown 不补写文件头或修改换行');
    final legacy = lib.create('旧版删除', '升级前的文案');
    discard(legacy);
    final db = sqlite3.open(p.join(lib.root.path, 'state.sqlite'));
    try {
      db.execute("DELETE FROM settings WHERE key LIKE 'trash.%'");
    } finally {
      db.dispose();
    }
    final entry = lib.trashedDocuments.single;
    final foreign =
        Library.open(Directory(p.join(temp.path, 'other')), desktop: false);
    try {
      refuses(() => foreign.restoreDocument(entry));
    } finally {
      foreign.close();
    }
    check(lib.restoreDocument(entry).id == legacy, '旧版归档仍可恢复，其他库无法使用本库条目');
    final folder2 = lib.createFolder('层级');
    final another = discard(lib.create('已变更', '原文', folder: folder2));
    final stale = lib.trashedDocuments.single;
    another.writeAsStringSync('已变更');
    refuses(() => lib.restoreDocument(stale));
    if (!Platform.isWindows) {
      final dir = another.parent;
      final moved = dir.renameSync(p.join(temp.path, '移走的目录'));
      Link(dir.path).createSync(moved.path);
      refuses(() => lib.restoreDocument(stale));
    }
    check(external.readAsStringSync() == '外部内容' && lib.trashedDocuments.isEmpty,
        '拒绝过期条目与目录链接');
  } finally {
    lib.close();
    temp.deleteSync(recursive: true);
  }
}
