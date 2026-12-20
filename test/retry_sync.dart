import 'dart:convert';
import 'dart:io';

import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void check(bool ok, String label) {
  if (!ok) throw StateError(label);
  print('PASS $label');
}

Future<void> main() async {
  final tmp = Directory.systemTemp.createTempSync('retry-sync-');
  Library open(bool desktop) =>
      Library.open(Directory(p.join(tmp.path, desktop ? 'pc' : 'phone')),
          desktop: desktop);
  var pc = open(true), phone = open(false);
  final item = Capture.fromShare('https://b23.tv/offlineRetry');
  try {
    final status = {'v': 1, 'op': 'status', 'id': item.id};
    final missing = await pc.serve(status);
    check(missing['discarded'] == true && pc.pending.isEmpty, '查询不存在的收藏不会创建任务');
    phone.enqueue(item);
    await phone.sync((request) {
      if (request['op'] == 'submit') {
        check(request['retry'] == false, '第一次提交不触发手动重试');
      }
      return pc.serve(request);
    });
    // Simulate an exhausted worker without waiting through five backoffs.
    final db = sqlite3.open(p.join(pc.root.path, 'state.sqlite'));
    try {
      db.execute("UPDATE jobs SET phase='retry',tries=5 WHERE id=?", [item.id]);
    } finally {
      db.dispose();
    }
    final exhausted = await pc.serve({...status, 'retry': true});
    check(
        exhausted['phase'] == 'retry' &&
            exhausted['exhausted'] == true &&
            !exhausted.containsKey('error') &&
            pc.pending.single['tries'] == 5,
        '通知只查询状态，不回传内容或重新排队');
    await phone.sync(pc.serve);
    check(phone.pending.single['next'] == -1, '手机收到重试次数已用尽的回执');

    // A poll can still be in flight when the user taps Retry.
    await phone.sync((request) async {
      final reply = await pc.serve(request);
      if (request['op'] == 'submit') phone.retry(item.id);
      return reply;
    });
    check(phone.phase(item.id) == 'local', '较早的轮询回执不能覆盖手动重试');
    try {
      await phone.sync((_) async => throw const SocketException('离线'));
      throw StateError('未模拟断网');
    } on SocketException {}
    phone.close();
    phone = open(false);
    try {
      await phone.sync((request) async {
        check(request['retry'] == true, '断网重启后仍会发送手动重试请求');
        final reply = await pc.serve(request);
        check(reply['phase'] == 'queued', '电脑收到重试后重新排队');
        throw const SocketException('回执丢失');
      });
      throw StateError('未模拟回执丢失');
    } on SocketException {}
    await pc.processNext((_) async => {'status': 'retry', 'message': '失败一次'});
    pc.close();
    pc = open(true);
    await phone.sync(pc.serve);
    check(pc.phase(item.id) == 'retry' && pc.pending.single['tries'] == 1,
        '已受理的重试在回执丢失后重投，保留电脑新一轮的失败次数');
    await phone.sync((request) {
      if (request['op'] == 'submit') {
        check(request['retry'] == false, '收到有效回执后恢复普通轮询');
      }
      return pc.serve(request);
    });
    phone.retry(item.id);
    await phone.sync(pc.serve);
    check(pc.phase(item.id) == 'queued' && pc.pending.single['tries'] == 0,
        '再次手动重试可以重新开始');
    await pc.processNext(
        (_) async => {'status': 'ready', 'title': '测试', 'markdown': '完成正文'});
    await phone.sync(pc.serve);
    check(phone.pending.isEmpty && phone.get(item.key)?.text == '完成正文',
        '取回正文后才移出待处理');
    final title = '${'文' * 340}🌟';
    final local = phone.get(item.key)!, remote = pc.get(item.key)!;
    phone.edit(item.key, local.revision, title, '保留手机正文');
    pc.edit(item.key, remote.revision, '电脑编辑', '保留电脑正文');
    final result = await phone.sync(pc.serve);
    final backup = phone.search().singleWhere((d) => d.folder == '冲突备份');
    check(
        result.conflicts == 1 &&
            utf8.encode(title).length == 1024 &&
            backup.title == '${'文' * 335}（本机冲突）' &&
            backup.text == '保留手机正文' &&
            phone.get(item.key)?.text == '保留电脑正文',
        '全长中文标题按完整字符留出后缀空间，两端正文均保留');
  } finally {
    pc.close();
    phone.close();
    tmp.deleteSync(recursive: true);
  }
}
