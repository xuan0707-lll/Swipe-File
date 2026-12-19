import 'dart:convert';
import 'dart:io';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void expect(bool ok, String what) {
  if (!ok) throw StateError(what);
  print('PASS $what');
}

Future<void> main() async {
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
