import 'dart:convert';
import 'dart:io';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void expect(bool ok, String what) {
  if (!ok) throw StateError(what);
  print('PASS $what');
}

Future<void> reusedImportPath() async {
  final root = Directory.systemTemp.createTempSync('swipe-reused-');
  final desktop = Directory(p.join(root.path, 'desktop'));
  final phone =
      Library.open(Directory(p.join(root.path, 'mobile')), desktop: false);
  var lib = Library.open(desktop, desktop: true);
  try {
    final archive = lib.createFolder('存档');
    // Scan both orders: unmarked first (root), then stamped first (archive).
    for (final start in ['', archive]) {
      final destination = start.isEmpty ? archive : '';
      final title = start.isEmpty ? '周记' : '月记';
      final source = File(p.join(lib.documents.path, start, '$title.md'))
        ..writeAsStringSync('$title 原稿');
      lib.refresh();
      final old = lib.search('$title 原稿').single;
      lib.moveDocuments([old.id], destination);
      await phone.sync(lib.serve);
      source.writeAsStringSync('$title 新稿');
      expect(lib.refresh().isEmpty, '$title 移动后原位导入同名文案均可见');
      final fresh = lib.search('$title 新稿').single;
      await phone.sync(lib.serve);
      expect(
          old.id != fresh.id &&
              lib.get(old.id)?.folder == destination &&
              fresh.folder == start &&
              source.readAsStringSync() == '$title 新稿' &&
              phone.get(old.id)?.text == '$title 原稿' &&
              phone.get(fresh.id)?.text == '$title 新稿',
          '$title 同步分别保留两篇文案，未改写新导入的原件');
      lib.deleteDocument(old.id, lib.get(old.id)!.revision);
      lib.close();
      lib = Library.open(desktop, desktop: true);
      expect(lib.get(old.id) == null && lib.get(fresh.id)?.text == '$title 新稿',
          '$title 删除原稿并重启后新稿编号保持不变');
    }
  } finally {
    lib.close();
    phone.close();
    root.deleteSync(recursive: true);
  }
}

Future<void> damagedRows() async {
  final root = Directory.systemTemp.createTempSync('swipe-rows-');
  var lib = Library.open(root, desktop: true);
  try {
    final folder = lib.createFolder('自定义');
    final id = lib.create('笔记', '保留的正文', folder: folder);
    lib.requestAnalysis(id, 'visual');
    final broken = Capture.fromShare('https://b23.tv/broken');
    final next = Capture.fromShare('https://b23.tv/next');
    lib.enqueue(broken);
    lib.enqueue(next);
    lib.close();
    final db = sqlite3.open(p.join(root.path, 'state.sqlite'));
    final payload = jsonEncode(Capture.fromShare(broken.url).toJson());
    try {
      db.execute("UPDATE catalog SET value='坏' WHERE key='f/自定义'");
      db.execute("UPDATE catalog SET stamp='坏' WHERE key='f/使用指南'");
      db.execute("INSERT INTO catalog VALUES ('f/..','0',1)");
      db.execute("UPDATE analysis_queue SET stamp='坏'");
      db.execute("UPDATE jobs SET payload=?,stamp='0' WHERE id=?",
          [payload, broken.id]);
      lib = Library.open(root, desktop: true);
      expect(
          lib.folderPaths.contains(folder) &&
              lib.folderPaths.contains('使用指南') &&
              !lib.folderPaths.contains('..') &&
              lib.get(id)?.text == '保留的正文' &&
              lib.claimAnalysis() == null &&
              (await lib.serve(
                      {'v': 1, 'op': 'analysis', 'requests': []}))['requests']
                  .isEmpty,
          '目录、顺序及整理请求异常不阻断打开文案或同步');
      final processed = <String>[];
      Future<Json> run(Capture item) async {
        processed.add(item.id);
        return {'status': 'ready', 'title': '正常文案', 'markdown': '正文'};
      }

      await lib.processNext(run);
      await lib.processNext(run);
      expect(
          processed.length == 1 &&
              processed.single == next.id &&
              lib.phase(next.id) == 'ready' &&
              lib.get(broken.key) == null &&
              db.select('SELECT payload FROM jobs WHERE id=?',
                      [broken.id]).single['payload'] ==
                  payload &&
              db
                      .select("SELECT * FROM analysis_queue WHERE stamp='坏'")
                      .length ==
                  1,
          '记录编号不匹配时跳过处理并保留异常原件，后续收藏正常入库');
    } finally {
      db.dispose();
    }
  } finally {
    lib.close();
    root.deleteSync(recursive: true);
  }
}

Future<void> fullSizeConflict() async {
  final root = Directory.systemTemp.createTempSync('swipe-full-size-');
  final desktop =
      Library.open(Directory(p.join(root.path, 'desktop')), desktop: true);
  final phone =
      Library.open(Directory(p.join(root.path, 'phone')), desktop: false);
  try {
    final id = desktop.create('原题', '');
    await phone.sync(desktop.serve);
    final base = phone.get(id)!;
    final body = 'x' * (1048576 - utf8.encode(base.markdown).length);
    final local = phone.edit(id, base.revision, base.title, body);
    desktop.edit(id, desktop.get(id)!.revision, '电脑端', '电脑正文');
    final result = await phone.sync(desktop.serve);
    final backup = phone.search().singleWhere((doc) => doc.folder == '冲突备份');
    expect(
        result.conflicts == 1 &&
            utf8.encode(local.markdown).length == 1048576 &&
            utf8.encode(backup.markdown).length == 1048576 &&
            backup.title == base.title &&
            backup.markdown.endsWith(body) &&
            phone.get(id)?.text == '电脑正文' &&
            (await phone.sync(desktop.serve)).conflicts == 0,
        '刚好 1 MiB 的文案保留完整本机副本，后续同步不受阻');
  } finally {
    phone.close();
    desktop.close();
    root.deleteSync(recursive: true);
  }
}

Future<void> main() async {
  await reusedImportPath();
  await damagedRows();
  await fullSizeConflict();
  final root = Directory.systemTemp.createTempSync('swipe-recovery-');
  var lib = Library.open(root, desktop: true);
  try {
    final img = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    final path = lib.storeImage(img);
    final large = lib.create('大文案', '![]($path)\n' * 11585);
    final small = lib.create('小文案', '![]($path)');
    final damaged = File(p.join(root.path, '回收站', '附件', p.basename(path)));
    final conflict = lib.createFolder('目录冲突');
    var deep = '';
    for (final folder in ['一', '二', '三', '四']) {
      deep = lib.createFolder(folder, parent: deep);
    }
    try {
      lib.moveDocuments([small, large], deep);
      throw StateError('未拒绝超限');
    } on FormatException {}
    expect(lib.get(small)!.folder.isEmpty && lib.refresh().isEmpty,
        '超限批量移动不提交任何位置');
    lib.close();
    final db = sqlite3.open(p.join(root.path, 'state.sqlite'));
    db.execute(
        "INSERT OR REPLACE INTO catalog VALUES (?,?,?)", ['d/$large', deep, 1]);
    db.dispose();
    final badPath = p.join(root.path, '文案库', conflict);
    Directory(badPath).deleteSync();
    File(badPath).writeAsStringSync('保留');
    lib = Library.open(root, desktop: true);
    expect(
        lib.refresh().length >= 2 &&
            lib.get(large)!.folder.isEmpty &&
            lib.get(small) != null,
        '旧版超限规则及目录被文件占用时仍能重启');
    lib.moveDocuments([large], '');
    lib.moveDocuments([small], deep);
    expect(lib.get(small)!.markdown.contains('../../../../附件/'), '其他文案可继续移动');
    final rev = lib.get(small)!.revision;
    try {
      lib.deleteDocuments({small: rev, large: 'stale'});
      throw Exception('未拒绝过期版本');
    } on StateError {}
    expect(!damaged.existsSync() && lib.get(small) != null, '批量删除校验失败没有附件残留');
    damaged.parent.createSync(recursive: true);
    damaged.writeAsStringSync('坏');
    lib.deleteDocument(small, rev);
    expect(
        base64Encode(damaged.readAsBytesSync()) == base64Encode(img) &&
            damaged.parent.listSync().length == 2,
        '损坏副本留存并修复');
    final capture = Capture.fromShare('https://www.douyin.com/video/12345');
    lib.enqueue(capture);
    await lib.processNext((_) async {
      final received = Library.open(root, desktop: true);
      try {
        await received.processNext((_) async => {
              'status': 'ready',
              'title': '先到达的内容',
              'markdown': '## 视频文案转写\n\n保留同步内容。\n',
            });
      } finally {
        received.close();
      }
      throw const FormatException('本机转写失败');
    });
    expect(
        lib.phase(capture.id) == 'ready' &&
            lib.get(capture.key)!.title == '先到达的内容',
        '异步处理期间同一作品已入库，无需再次转写');
    for (final ext in ['png', 'webp', 'gif', 'jpg']) {
      final sample = Capture.fromShare('https://b23.tv/Cover$ext');
      lib.enqueue(sample);
      final broken = '![视频封面](../附件/${'a' * 64}.$ext)';
      await lib.processNext((_) async => {
            'status': 'ready',
            'title': '无封面$ext',
            'cover': 'invalid',
            'markdown': '## 视频文案转写\n\n正文\n\n$broken\n',
          });
      expect(lib.get(sample.key)?.markdown.contains(broken) == false,
          '移除无效 $ext 封面');
    }
  } finally {
    lib.close();
    root.deleteSync(recursive: true);
  }
}
