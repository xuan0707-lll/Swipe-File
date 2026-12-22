import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;

int assertions = 0;
void check(bool ok, String s) {
  if (!ok) throw StateError(s);
  print('PASS ${++assertions} $s');
}

Future<void> main(List<String> args) async {
  final root = Directory.systemTemp.createTempSync('inspiration-v2-check-');
  final mobile = Directory(p.join(root.path, 'mobile'));
  final desk = Directory(p.join(root.path, 'desktop'));
  final documents = Directory(p.join(root.path, 'Documents'));
  Library openPhone() =>
      Library.open(mobile, desktop: false, documentParent: documents);
  var phone = openPhone();
  final mac = Library.open(desk, desktop: true);
  InboxServer? server;
  try {
    final inbox = Directory(p.join(root.path, 'Inbox'))..createSync();
    const link = 'https://www.bilibili.com/video/BV1xx411c7mD';
    const note = '把开头的环境声留下。';
    final cli = Platform.environment['CAPTURE_CLI'];
    if (cli != null) {
      final r = await Process.run(
          cli, ['--output', inbox.path, '分享文字 $link 其他文字', note]);
      check(r.exitCode == 0, 'Swift 离线收藏写入');
    } else {
      final c = Capture.fromShare('分享文字 $link 其他文字', note: note);
      File(p.join(inbox.path, '${c.id}.json'))
          .writeAsStringSync(jsonEncode(c.toJson()));
    }
    File(p.join(inbox.path, 'bad.json')).writeAsStringSync('{');
    final imported = phone.importInbox(inbox);
    check(imported.added == 1 && imported.skipped.length == 1,
        '损坏的文件被隔离，不阻止其他收藏');
    check(phone.importInbox(inbox).added == 0, '同一份原件只入队一次');
    phone.close();
    phone = openPhone();
    check(phone.pending.length == 1, '重启后未发任务仍在');
    try {
      await phone.sync((_) async => throw const SocketException('offline'));
    } on SocketException {
      check(phone.pending.single['phase'] == 'local', '断网保持未发送');
    }
    Exchange send = mac.serve;
    if (args.contains('--https')) {
      final key = File(p.join(root.path, 'temp.key')),
          cert = File(p.join(root.path, 'temp.pem'));
      // Same pure-Dart certificate the Windows app creates (no OpenSSL).
      await writeSelfSignedCertificate(certificate: cert, privateKey: key);
      server = await InboxServer.start(
          certificatePem: cert, privateKeyPem: key, onSync: mac.serve);
      final client = await InboxClient.pair(server.issuePairingCode());
      send = client.sync;
      check(client.deviceId.isNotEmpty, '真实 HTTPS 回环配对');
    }
    try {
      await phone.sync((packet) async {
        await send(packet);
        throw const SocketException('no receipt');
      });
    } on SocketException {
      check(mac.pending.length == 1, '模拟电脑已接收但回执丢失');
    }
    await phone.sync(send);
    check(mac.pending.length == 1 && phone.pending.single['phase'] == 'queued',
        '重传去重，双方状态正确');
    final worker = LocalWorker(File('worker/process.py').absolute.path,
        fixture: true,
        python: Platform.isMacOS ? '/usr/bin/python3' : 'python3');
    final req = mac.pending.single['id'];
    await mac
        .processNext((_) async => {'status': 'retry', 'message': '视频暂时无法访问。'});
    check(mac.phase(req) == 'retry', '抓取失败保留原始任务');
    mac.retry(req);
    await mac.processNext(worker.call);
    check(mac.phase(req) == 'ready', '调用独立 Python 字幕处理模块生成文案');
    check((await phone.sync(send)).pulled == 1 && phone.pending.isEmpty,
        '手机取回 Markdown 后确认');
    final a = phone.search('注意力').single;
    check(
        a.text.contains('窗外下起雨') &&
            !a.text.contains('##') &&
            !a.text.contains(note) &&
            !a.text.contains('本机自动转写') &&
            a.annotation == note,
        '中文检索和纯正文提取');
    check(
        File(a.path).readAsStringSync() ==
            File(mac.get(a.id)!.path).readAsStringSync(),
        '文件两端字节一致');
    check((await phone.sync(send)).pulled == 0, '未变更的文案不再回传');
    phone.edit(a.id, a.revision, a.title, a.markdown.replaceFirst('窗外', '窗台外'));
    await phone.sync(send);
    check(mac.search('窗台外').length == 1, '手机修改同步回电脑');
    final m = mac.get(a.id)!;
    File(m.path).writeAsStringSync(m.markdown.replaceFirst('窗台外', '电脑端修改'));
    bool protected = false;
    try {
      mac.edit(m.id, m.revision, m.title, m.markdown);
    } on StateError {
      protected = true;
    }
    check(protected, '外部修改不被旧编辑器覆盖');
    final b = phone.get(a.id)!;
    phone.edit(
        a.id, b.revision, b.title, b.markdown.replaceFirst('窗台外', '手机端修改'));
    check(
        (await phone.sync(send)).conflicts == 1 &&
            phone.search('手机端修改').single.folder == '冲突备份' &&
            phone.search('电脑端修改').single.id == a.id,
        '同改保留两个版本');
    final dup = Capture.fromShare(link, note: '还有一条新批注');
    mac.enqueue(dup);
    var reran = false;
    await mac.processNext((_) async {
      reran = true;
      return {};
    });
    check(!reran && mac.search().single.markdown.contains(dup.note),
        '重复链接不重复转写并保留新批注');
    final memo = mac.create('../CON: 写作/手记', '白纸上只有 **一句话**。');
    check(
        mac.get(memo)!.text == '白纸上只有 一句话。' &&
            p.isWithin(desk.path, mac.get(memo)!.path),
        '手写文案始终写在库内');
    mac.setStar(memo, true);
    mac.refresh();
    check(mac.get(memo)!.favorite, '索引重建保留收藏标记');
    check(
        Capture.fromShare('复制 http://xhslink.com/a/abc123 。').url ==
            'https://xhslink.com/a/abc123',
        '小红书链接规范化');
    for (final bad in [
      'https://b23.tv.example.org/s',
      'https://b23.tv@nowhere.com/abc',
      'javascript:alert(0)'
    ]) {
      bool refused = false;
      try {
        Capture.fromShare(bad);
      } on FormatException {
        refused = true;
      }
      check(refused, '拒绝无效分享');
    }
    bool isolated = false;
    try {
      Library.open(inbox, desktop: true);
    } on FileSystemException {
      isolated = true;
    }
    check(isolated, '拒绝在非空旧目录初始化');

    // 0.4 sidebar: sources are views by platform, my folders carry a color.
    check(
        Library.sources.join(',') == '抖音,小红书,哔哩哔哩,公众号' &&
            mac.myFolders.contains('使用指南') &&
            !mac.myFolders.any(Library.sources.contains) &&
            mac.folderPaths.toSet().containsAll(Library.sources),
        '旧库升级后平台文件夹归入来源，不在我的文件夹重复，也不丢失');
    check(
        Capture.fromShare('分享 http://mp.weixin.qq.com/s/Abc_123。').url ==
                'https://mp.weixin.qq.com/s/Abc_123' &&
            Capture.fromShare(
                    'https://mp.weixin.qq.com/s?__biz=MzA=&mid=1&idx=1&sn=abc')
                .url
                .contains('__biz=MzA=') &&
            sourcePlatform('mp.weixin.qq.com') == '公众号' &&
            sourcePlatform('微信公众号') == '公众号',
        '公众号链接规范化与来源识别');
    for (final bad in [
      'https://mp.weixin.qq.com/s',
      'https://mp.weixin.qq.com/mp/profile_ext?action=home',
      'https://mp.weixin.qq.com.evil.test/s/Abc123',
    ]) {
      bool refused = false;
      try {
        Capture.fromShare(bad);
      } on FormatException {
        refused = true;
      }
      check(refused, '拒绝无效公众号链接');
    }
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a7JkAAAAASUVORK5CYII=');
    final pngName = '${sha256.convert(png)}.png';
    final fakeName = '${'0' * 64}.png';
    final wx = Capture.fromShare('https://mp.weixin.qq.com/s/InlineImgTest');
    mac.enqueue(wx);
    await mac.processNext((_) async => {
          'status': 'ready',
          'title': '图文测试',
          'markdown':
              '---\n来源: "${wx.url}"\n平台: "公众号"\n内容类型: "文章"\n标题: "图文测试"\n---\n\n'
                  '## 文章正文\n\n第一段\n\n![配图](../附件/$pngName)\n\n![坏图](../附件/$fakeName)\n\n第二段\n',
          'images': {
            pngName: base64Encode(png),
            fakeName: 'not-valid-base64!!!',
          },
        });
    final wxDoc = mac.get(wx.key)!;
    check(
        wxDoc.markdown.contains(pngName) &&
            !wxDoc.markdown.contains(fakeName) &&
            mac.imageFile('../附件/$pngName') != null &&
            plainCopy(wxDoc.markdown).contains('第一段') &&
            plainCopy(wxDoc.markdown).contains('第二段') &&
            !plainCopy(wxDoc.markdown).contains('附件/'),
        '公众号内嵌多图入库、剔除坏图且纯正文不含图片链接');
    final douyin = mac.create('抖音样例', '---\n平台: "douyin"\n作者: "某人"\n---\n\n正文。',
        folder: '抖音');
    final tools = mac.createFolder('AI 工具');
    mac.moveDocuments([douyin], tools);
    check(
        mac.get(douyin)!.folder == tools &&
            mac.fromSource('抖音').any((d) => d.id == douyin) &&
            !mac.fromSource('小红书').any((d) => d.id == douyin) &&
            sourcePlatform('douyin') == '抖音' &&
            sourcePlatform('www.bilibili.com') == '哔哩哔哩' &&
            sourcePlatform('xhslink.com') == '小红书',
        '抖音文案移到 AI 工具后，来源 > 抖音 仍能列出它');
    await phone.sync(send);
    phone.setFolderColor('AI 工具', 'blue');
    phone.close();
    phone = openPhone();
    check(phone.folderColors['AI 工具'] == 'blue', '文件夹颜色重启后保留');
    await phone.sync(send);
    check(mac.folderColors['AI 工具'] == 'blue', '文件夹颜色同步到电脑');
    mac.renameFolder('AI 工具', '工具箱');
    mac.setFolderColor('使用指南', 'green');
    await phone.sync(send);
    check(
        phone.folderColors['工具箱'] == 'blue' &&
            !phone.folderColors.containsKey('AI 工具') &&
            phone.folderColors['使用指南'] == 'green',
        '改名后颜色跟随文件夹，电脑改色同步到手机');
    phone.setFolderColor('工具箱', '');
    await phone.sync(send);
    check(!mac.folderColors.containsKey('工具箱'), '恢复默认颜色同步到电脑');
    var badColor = false;
    try {
      mac.setFolderColor('使用指南', 'chartreuse');
    } on FormatException {
      badColor = true;
    }
    check(badColor && Library.folderColorNames.length == 8, '只接受 8 个预设颜色');
    final legacyServe =
        await mac.serve({'v': 1, 'op': 'list', 'catalog': <String, dynamic>{}});
    check(
        !(legacyServe['catalog'] as Json).keys.any((k) =>
            !k.startsWith('f/') && !k.startsWith('d/') && !k.startsWith('a/')),
        '旧版设备收到的目录信息不含新字段');
    final cover = mac.storeImage(
        base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw=='));
    final original = mac.create('回收测试', '![图]($cover)\n保留原文。', folder: '工具箱');
    mac.setStar(original, true);
    mac.requestAnalysis(original, 'visual');
    final doc = mac.get(original)!;
    final removed = File(mac.deleteDocument(original, doc.revision));
    mac.refresh();
    check(
        mac.get(original) == null &&
            mac.search('保留原文').isEmpty &&
            !mac.isVisual(original) &&
            !File(doc.path).existsSync() &&
            removed.readAsStringSync() == doc.markdown &&
            p.isWithin(p.join(desk.path, '回收站', '工具箱'), removed.path) &&
            File(p.join(removed.parent.path, cover)).existsSync() &&
            mac.imageFile(cover) != null,
        '删除收藏文案移到回收站，原文和本机图片仍可读，索引和识别任务已清理');
    final local = phone.get(douyin)!;
    final localBackup = phone.deleteDocument(douyin, local.revision);
    phone.close();
    phone = openPhone();
    await phone.sync(send);
    check(
        p.isWithin(p.join(documents.path, '回收站'), localBackup) &&
            mac.get(douyin) != null &&
            phone.get(douyin) == null,
        '手机回收站在可访问的 Documents 下，重启再同步不会取回删除内容，也不删除电脑副本');
    final cancelled = Capture.fromShare('https://v.douyin.com/offline');
    final saved = File(p.join(inbox.path, '${cancelled.id}.json'))
      ..writeAsStringSync(jsonEncode(cancelled.toJson()));
    phone.importInbox(inbox);
    phone.deletePending(cancelled.id);
    phone.retry(cancelled.id);
    phone.close();
    phone = openPhone();
    check(
        !saved.existsSync() &&
            phone.importInbox(inbox).added == 0 &&
            phone.pending.isEmpty &&
            (await phone.sync(send)).sent == 0 &&
            mac.pending.isEmpty,
        '手机取消未提交的收藏，旧收件箱、手动重试和重启都不会重新发送');
    for (final success in [true, false]) {
      final active = Capture.fromShare('https://v.douyin.com/active-$success');
      phone.enqueue(active);
      await phone.sync(send);
      await mac.processNext((_) async {
        mac.deletePending(active.id);
        if (!success) throw StateError('转写失败');
        return {'status': 'ready', 'title': '晚到的文案', 'markdown': '迟到的结果'};
      });
      check(mac.pending.isEmpty && mac.get(active.key) == null,
          '删除正在转写的任务后，${success ? "晚到结果不入库" : "异常不再触发重试"}');
      await phone.sync(send);
      check(phone.pending.isEmpty && mac.pending.isEmpty,
          '手机能获知电脑已取消的转写，旧请求不阻塞后续同步');
    }
    final waiting = Capture.fromShare('https://v.douyin.com/arriving');
    phone.enqueue(waiting);
    await phone.sync((packet) async {
      final response = await send(packet);
      if (packet['op'] == 'submit') {
        phone.deletePending(waiting.id);
        await mac.processNext((_) async =>
            {'status': 'ready', 'title': '旧任务', 'markdown': '电脑上的文案'});
      }
      return response;
    });
    await phone.sync(send);
    check(
        phone.pending.isEmpty &&
            phone.get(waiting.key) == null &&
            mac.get(waiting.key) != null,
        '回执到达前在手机取消，电脑已有的文案不丢，手机也不会再收到旧结果');
    final again = Capture.fromShare(waiting.url, note: '重新收藏');
    phone.enqueue(again);
    await phone.sync(send);
    await mac.processNext((_) async => throw StateError('不应重新抓取。'));
    await phone.sync(send);
    check(
        phone.get(again.key)?.annotation == again.note && phone.pending.isEmpty,
        '主动重新收藏同一链接仍可取回文案');
    final early = Capture.fromShare('https://v.douyin.com/early');
    phone.enqueue(early);
    await phone.sync(send);
    await mac.processNext((_) async =>
        {'status': 'ready', 'title': '刚刚转写完', 'markdown': '不再需要。'});
    final newlyReady = mac.get(early.key)!;
    mac.deleteDocument(newlyReady.id, newlyReady.revision);
    await phone.sync(send);
    check(phone.pending.isEmpty && phone.get(early.key) == null,
        '电脑在手机取回前删掉刚生成的文案，手机不会一直卡在正在取回');
    final clash = mac.create('回收测试', '本机有另一个同名文件。', folder: '工具箱');
    final second = mac.get(clash)!;
    File(second.path).writeAsStringSync('刚在其他软件里修改过。');
    var stale = false;
    try {
      mac.deleteDocument(clash, second.revision);
    } on StateError {
      stale = true;
    }
    check(stale && File(second.path).readAsStringSync() == '刚在其他软件里修改过。',
        '删除前检测外部修改，保留最新的文件');
    File(second.path).writeAsStringSync(second.markdown);
    final other = File(mac.deleteDocument(clash, second.revision));
    check(
        removed.readAsStringSync() == doc.markdown &&
            other.readAsStringSync() == second.markdown,
        '同名文案不会覆盖回收站原件');
    removed.copySync(doc.path);
    mac.refresh();
    await phone.sync(send);
    check(
        mac.get(original)?.favorite == false &&
            phone.get(original)?.text == doc.text,
        '手动把文件放回原目录后正常同步，不带旧星标');
    final unconfirmed = phone.create('撤销测试', '正文');
    var dropped = false;
    try {
      await phone.sync((packet) async {
        final response = await send(packet);
        if (packet['op'] == 'page' && packet['id'] == unconfirmed) {
          final received = mac.get(unconfirmed)!;
          mac.deleteDocument(unconfirmed, received.revision);
          dropped = true;
          throw const SocketException('丢失回执');
        }
        return response;
      });
    } on SocketException {
      if (!dropped) rethrow;
    }
    await phone.sync(send);
    check(
        dropped &&
            mac.get(unconfirmed) == null &&
            phone.get(unconfirmed)?.title == '撤销测试',
        '电脑删除的文案不因手机重传同一份新建请求而复现');
    final staleInbox = Capture.fromShare(waiting.url);
    final firstInbox = File(p.join(inbox.path, '${again.id}.json'))
      ..writeAsStringSync(jsonEncode(again.toJson()));
    final changedInbox = File(p.join(inbox.path, '${staleInbox.id}.json'))
      ..writeAsStringSync(jsonEncode(staleInbox.toJson()));
    final originalReceipt = base64Encode(firstInbox.readAsBytesSync());
    phone.importInbox(inbox);
    final completed = Directory(p.join(root.path, 'InboxCompleted'))
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .singleWhere((f) => p.basename(f.path) == p.basename(firstInbox.path));
    bool archived() =>
        !firstInbox.existsSync() &&
        base64Encode(completed.readAsBytesSync()) == originalReceipt &&
        phone.phase(again.id) == 'ready';
    changedInbox.writeAsStringSync(jsonEncode(cancelled.toJson()));
    var refused = false;
    try {
      phone.deleteDocument(again.key, phone.get(again.key)!.revision);
    } on StateError {
      refused = true;
    }
    check(
        refused &&
            archived() &&
            changedInbox.existsSync() &&
            phone.get(again.key) != null &&
            phone.pending.single['id'] == staleInbox.id,
        '批量移出遇到变动，文案与待发任务仍在原位，已完成的原件完整归档');
    final finishing = Capture.fromShare('https://v.douyin.com/finishing');
    final queued = Capture.fromShare('https://v.douyin.com/queued');
    mac.enqueue(finishing);
    final result = await mac.processNext((_) async {
      mac.enqueue(queued);
      return {'status': 'ready', 'title': '刚刚生成', 'markdown': '保留结果。'};
    });
    final late = Capture.fromShare(queued.url, note: '同链接的新任务');
    mac.enqueue(late);
    final removedIds = mac.clearPending({finishing.id, queued.id});
    check(
        result &&
            removedIds.length == 1 &&
            removedIds.contains(queued.id) &&
            mac.pending.single['id'] == late.id &&
            mac.get(finishing.key)?.text == '保留结果。' &&
            mac.clearPending({finishing.id, queued.id}).isEmpty,
        '批量清除只影响确认范围内仍未完成的任务，保留刚生成的文案与同链接的新任务');
    final otherTask = Capture.fromShare('https://v.douyin.com/other');
    final otherFile = File(p.join(inbox.path, '${otherTask.id}.json'))
      ..writeAsStringSync(jsonEncode(otherTask.toJson()));
    phone.importInbox(inbox);
    final confirmed = {otherTask.id, staleInbox.id};
    var aborted = false;
    try {
      phone.clearPending(confirmed);
    } on StateError {
      aborted = true;
    }
    check(aborted && otherFile.existsSync() && phone.pending.length == 2,
        '收件箱中的一条收藏发生变化时整批取消，不会清掉其他任务');
    changedInbox.writeAsStringSync(jsonEncode(staleInbox.toJson()));
    check(
        phone.clearPending(confirmed).length == 2 &&
            !otherFile.existsSync() &&
            !changedInbox.existsSync() &&
            archived() &&
            phone.get(again.key) != null &&
            phone.pending.isEmpty,
        '手机批量清空移出对应的原生待发文件，已完成的文案和回执均保留');
    print('全部 $assertions 项通过。');
  } finally {
    await server?.close();
    mac.close();
    phone.close();
    root.deleteSync(recursive: true);
  }
}
