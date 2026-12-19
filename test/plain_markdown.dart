import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;

void check(bool condition, String description) {
  if (!condition) throw StateError(description);
  print('PASS $description');
}

File imported(Library library, String name, String body) =>
    File(p.join(library.documents.path, '我的收藏', '$name.md'))
      ..writeAsStringSync(body, flush: true);

Future<void> main() async {
  final root = Directory.systemTemp.createTempSync('inspiration-plain-md-');
  final phone =
      Library.open(Directory(p.join(root.path, 'phone')), desktop: false);
  final mac = Library.open(Directory(p.join(root.path, 'mac')), desktop: true);
  try {
    const body = '## 我想怎么用\r\n\r\n第一段。\r\n\r\n第二段。\r\n\r\n## 正文\r\n\r\n**雨后**';
    final original = imported(mac, '普通手记', body);
    const mobileBody = '手机备忘\n\n## 我想怎么用\n\n留到周五';
    final local = imported(phone, '手机手记', mobileBody);
    final first = await phone.sync(mac.serve);
    check(
        first.pulled == 1 &&
            first.conflicts == 0 &&
            mac.search().length == 2 &&
            phone.search().length == 2,
        '两端均可加入没有文件头的 Markdown');
    check(
        original.readAsStringSync() == body &&
            local.readAsStringSync() == mobileBody,
        '导入和首次同步不回写原文件');
    final a = mac.search('雨后').single;
    final b = phone.search('手机备忘').single;
    check(
        a.annotation == '第一段。\n\n第二段。' &&
            phone.get(a.id)!.annotation == a.annotation &&
            b.annotation == '留到周五' &&
            mac.get(b.id)!.annotation == b.annotation,
        '多段批注、不同换行格式和文档末尾批注均可读取');
    int pages = 0;
    Future<Json> counted(Json input) {
      if (input['op'] == 'page') pages++;
      return mac.serve(input);
    }

    await phone.sync(counted);
    check(
        pages == 0 &&
            original.readAsStringSync() == body &&
            local.readAsStringSync() == mobileBody,
        '重复同步不重发、不改原文');

    original.writeAsStringSync(body.replaceFirst('雨后', '雨后傍晚'));
    bool rejected = false;
    try {
      mac.edit(a.id, a.revision, a.title, '旧版内容');
    } on StateError {
      rejected = true;
    }
    check(rejected && original.readAsStringSync().contains('雨后傍晚'),
        '导入文件被外部修改后，拒绝旧版本覆盖');
    final second = await phone.sync(mac.serve);
    check(
        second.pulled == 1 &&
            second.conflicts == 0 &&
            phone.get(a.id)!.markdown.contains('雨后傍晚') &&
            !original.readAsStringSync().contains('灵感编号'),
        '外部编辑的普通文件重新同步后仍无损');
    final edited = phone.edit(b.id, b.revision, b.title, '手机主动保存。');
    check(
        edited.markdown.contains('灵感编号') &&
            local.readAsStringSync() == edited.markdown,
        '明确保存时才写入文件头');
    await phone.sync(mac.serve);
    check(mac.get(b.id)!.markdown == edited.markdown, '编辑后的文件保持原编号');
    original.writeAsStringSync('电脑端编辑。');
    final mobile = phone.get(a.id)!;
    phone.edit(a.id, mobile.revision, mobile.title, '手机端编辑。');
    final third = await phone.sync(mac.serve);
    check(
        third.conflicts == 1 &&
            phone.search('手机端编辑').single.folder == '冲突备份' &&
            phone.get(a.id)!.markdown.contains('电脑端编辑。') &&
            original.readAsStringSync() == '电脑端编辑。',
        '双端修改保留冲突副本');
    final thirdCopy = phone.get(a.id)!;
    check(thirdCopy.annotation.isEmpty, '无批注时返回空串');
    final before = original.readAsStringSync();
    bool bad = false;
    try {
      final remote = (await mac.serve({'op': 'list', 'v': 1}))['pages'] as Json;
      await mac.serve({
        'op': 'page',
        'v': 1,
        'id': a.id,
        'base': remote[a.id],
        'write': {'folder': '我的收藏', 'title': a.title, 'text': '无编号的远程输入'}
      });
    } on FormatException {
      bad = true;
    }
    check(bad && original.readAsStringSync() == before, '未带合法编号的远程数据仍被拒绝');
    final crlf = File(mac.get(b.id)!.path);
    final converted = crlf.readAsStringSync().replaceAll('\n', '\r\n');
    crlf.writeAsStringSync(converted);
    pages = 0;
    await phone.sync(counted);
    check(
        pages == 0 &&
            crlf.readAsStringSync() == converted &&
            mac.get(b.id) != null,
        '外部改用 CRLF 后保留文件编号，不产生副本');

    check(
        NoteFormat.source ==
            File(p.join('worker', 'note_format.json')).readAsStringSync(),
        '核心库与处理程序读取同一份笔记格式定义');
    for (final (heading, name, remark, transcript) in [
      ('视频口播全文', '视频文案转写', '我的备注', '视频口播全文'),
      ('口播正文', '视频文案转写', '我的备注', '口播正文'),
      ('我想怎么用', '我的备注', '我想怎么用', '视频文案转写'),
    ]) {
      final legacy = imported(mac, '旧格式$heading',
          '---\n来源: "https://b23.tv/Old"\n---\n\n## $remark\n\n旧批注\n\n## $transcript\n\n旧口播。\n\n## 概要\n\n旧概要。\n');
      mac.refresh();
      final doc = mac.search('旧口播').firstWhere((d) => d.path == legacy.path);
      check(
          NoteFormat.canonical(heading) == name &&
              doc.text == '旧口播。' &&
              doc.annotation == '旧批注',
          '旧小节名「$heading」识别为「$name」，正文与备注分开读取');
      legacy.deleteSync();
      mac.refresh();
    }

    {
      final png = File(p.join('app', 'assets', 'icon.png')).readAsBytesSync();
      final name = '${sha256.convert(png)}.png';
      final bare = imported(mac, '缺封面的旧笔记',
          '---\n来源: "https://b23.tv/Bare"\n---\n\n## 视频文案转写\n\n正文。\n');
      mac.refresh();
      final doc = mac.search('正文').firstWhere((d) => d.path == bare.path);
      final filled = mac.fillMissing(doc, {
        'status': 'ready',
        'cover': base64Encode(png),
        'markdown': '---\n来源: "https://b23.tv/Bare"\n---\n\n'
            '![${NoteFormat.cover('video')}](../附件/$name)\n\n'
            '## ${NoteFormat.name('publish_title')}\n\n原标题\n',
      });
      final body = filled.markdown.split(RegExp(r'^---$', multiLine: true)).last;
      check(
          body.trimLeft().startsWith('![视频封面](') &&
              body.contains('## 发布标题\n\n原标题') &&
              body.contains('## 视频文案转写\n\n正文。') &&
              mac.imageFile('../附件/$name') != null,
          '补齐资料时新封面放在最上面，原文保留');
      File(filled.path).deleteSync();
      mac.refresh();
    }

    for (final name in ['画面识别', '画面灵感']) {
      var refused = false;
      try {
        mac.createFolder(name);
      } on FormatException {
        refused = true;
      }
      check(refused && !mac.folderPaths.contains(name),
          '「$name」是特殊文件夹，不能作为普通文件夹创建');
    }
    check(NoteFormat.folder('visual') == '画面识别' &&
            NoteFormat.folderLegacy('visual').contains('画面灵感'),
        '「画面灵感」识别为「画面识别」');

    final oversized = imported(mac, '过长的无文件头笔记', 'a' * 1048576);
    final malformed = imported(mac, '异常文档', '部分\u0000内容');
    final valid = imported(mac, '正常笔记', '普通文案。');
    final skipped = mac.refresh();
    final extra = await phone.sync(mac.serve);
    check(
        skipped.contains(oversized.path) &&
            skipped.contains(malformed.path) &&
            extra.pulled == 1 &&
            phone.search('普通文案').length == 1 &&
            valid.readAsStringSync() == '普通文案。' &&
            oversized.lengthSync() == 1048576 &&
            malformed.readAsStringSync() == '部分\u0000内容',
        '超限和异常导入原样保留，其他合法文档仍能同步');
  } finally {
    phone.close();
    mac.close();
    root.deleteSync(recursive: true);
  }
}
