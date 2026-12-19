import 'dart:convert';
import 'dart:io';

import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;

void check(bool ok, String label) {
  if (!ok) throw StateError(label);
  print('PASS $label');
}

Future<void> main() async {
  final root = Directory.systemTemp.createTempSync('swipe-native-replay-');
  Directory dir(String name) => Directory(p.join(root.path, name));
  final inbox = dir('Inbox')..createSync();
  final archives = dir('InboxCompleted');
  final receipts = dir('InboxReceipts')..createSync();
  final external = dir('external')..createSync();
  Library open() => Library.open(dir('phone'),
      desktop: false, documentParent: dir('Documents'));
  var phone = open();
  final a = Library.open(dir('A'), desktop: true);
  final b = Library.open(dir('B'), desktop: true);
  final item = Capture.fromShare('https://b23.tv/archive', note: '旧电脑处理过');
  final source = File(p.join(inbox.path, '${item.id}.json'));
  final raw = const JsonEncoder.withIndent('  ')
          .convert(Map.fromEntries(item.toJson().entries.toList().reversed)) +
      '\n';
  final receipt = File(p.join(receipts.path, '${item.id}.ack'))
    ..writeAsStringSync('computer-A');
  List<File> copies() => archives
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => p.basename(f.path) == p.basename(source.path))
      .toList();
  try {
    source.writeAsStringSync(raw);
    phone.importInbox(inbox);
    await phone.sync(a.serve);
    check(phone.phase(item.id) == 'queued' && source.readAsStringSync() == raw,
        '电脑只接受任务，保留原生待发文件');
    await a.processNext(
        (_) async => {'status': 'ready', 'title': '初稿', 'markdown': '取回正文'});
    try {
      await phone.sync((q) async {
        if (q['op'] == 'page') throw const SocketException('断开');
        return a.serve(q);
      });
      throw StateError('未模拟中断');
    } on SocketException {}
    phone.close();
    phone = open();
    phone.importInbox(inbox);
    phone.archiveCompletedInbox(beforePairing: true);
    check(
        phone.phase(item.id) == 'receiving' && source.readAsStringSync() == raw,
        '收到完成回执但正文中断，重启及配对检查不归档');
    await phone.sync(a.serve);
    check(
        phone.phase(item.id) == 'ready' &&
            phone.get(item.key)?.text == '取回正文' &&
            !source.existsSync() &&
            copies().single.readAsStringSync() == raw &&
            receipt.readAsStringSync() == 'computer-A',
        '取回正文后原件逐字节保留，原生回执不变');
    source.writeAsStringSync(raw);
    phone.close();
    phone = open();
    check(
        phone.importInbox(inbox).added == 0 &&
            !source.existsSync() &&
            copies().length == 2 &&
            copies().every((f) => f.readAsStringSync() == raw),
        '升级或重启后清理存量已完成原件，不覆盖先前副本');
    final other = File(p.join(external.path, p.basename(source.path)))
      ..writeAsStringSync(raw);
    phone.importInbox(external);
    check(other.readAsStringSync() == raw && copies().length == 2,
        '仅处理本机收件箱，未移动外部目录中的同一份文件');
    final changed = jsonEncode({...item.toJson(), 'note': '内容已变'});
    source.writeAsStringSync(changed);
    check(
        phone.importInbox(inbox).skipped.contains(source.path) &&
            source.readAsStringSync() == changed,
        '同一编号内容不同，原件保留并报告');
    source.deleteSync();
    if (!Platform.isWindows) {
      final link = Link(source.path)..createSync(other.path);
      phone.archiveCompletedInbox(beforePairing: true);
      check(
          link.existsSync() &&
              other.readAsStringSync() == raw &&
              copies().length == 2,
          '不跟随原件符号链接');
      link.deleteSync();
      final old = archives.renameSync(dir('old').path);
      final blocked = Link(archives.path)..createSync(external.path);
      source.writeAsStringSync(raw);
      var stopped = false;
      try {
        phone.archiveCompletedInbox(beforePairing: true);
      } on StateError {
        stopped = true;
      }
      check(
          stopped &&
              source.readAsStringSync() == raw &&
              external.listSync().length == 1,
          '归档目录为链接时原件不动，禁止带着已完成任务换电脑');
      blocked.deleteSync();
      old.renameSync(archives.path);
    }
    source.writeAsStringSync(raw);
    phone.archiveCompletedInbox(beforePairing: true);
    check(!source.existsSync() && copies().length == 3, '换电脑前再核对旧版残留的完成记录');
    final note = phone.create('普通文案', '可正常同步');
    final pending = Capture.fromShare('https://b23.tv/new');
    final queued = File(p.join(inbox.path, '${pending.id}.json'))
      ..writeAsStringSync(jsonEncode(pending.toJson()));
    phone.importInbox(inbox);
    final sent = <String>[];
    await phone.sync((q) {
      if (q['op'] == 'submit') sent.add(q['entry']['id'] as String);
      return b.serve(q);
    });
    check(
        sent.length == 1 &&
            sent.single == pending.id &&
            b.phase(item.id) == null &&
            b.get(note)?.text == '可正常同步' &&
            queued.existsSync() &&
            inbox.listSync().whereType<File>().single.path == queued.path,
        '重配仅提交未完成任务，原生目录无历史原件，普通文案照常同步');
  } finally {
    phone.close();
    a.close();
    b.close();
    root.deleteSync(recursive: true);
  }
}
