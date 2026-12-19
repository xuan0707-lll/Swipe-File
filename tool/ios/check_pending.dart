import 'dart:convert';
import 'dart:io';
import 'package:inspiration_core/inspiration_core.dart';

void check(bool ok, String title) {
  if (!ok) throw StateError(title);
  print('PASS $title');
}

Future<void> main(List<String> args) async {
  final root = Directory.systemTemp.createTempSync('inbox-shortcut-check-');
  final host = Library.open(Directory('${root.path}/Mac'), desktop: true);
  final phone = Library.open(Directory('${root.path}/Phone'), desktop: false);
  InboxServer? server;
  try {
    final cert = File('${root.path}/test.pem');
    final key = File('${root.path}/test.key');
    final pem = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-subj',
      '/CN=InspirationInbox',
      '-keyout',
      key.path,
      '-out',
      cert.path
    ]);
    if (pem.exitCode != 0) throw StateError('Test certificate creation failed');
    var calls = 0;
    var wrongReceipt = true;
    void Function(String id)? onSubmit;
    server = await InboxServer.start(
        certificatePem: cert,
        privateKeyPem: key,
        onSync: (packet) async {
          calls++;
          check(packet['op'] == 'submit' && packet['v'] == 1, '只提交收藏');
          onSubmit?.call(packet['entry']['id']);
          final result = await host.serve(packet);
          if (wrongReceipt) return {...result, 'id': 'other'};
          return result;
        });
    final client = await InboxClient.pair(server.issuePairingCode());
    final credential = client.exportCredential();
    final entry = Capture.fromShare('https://b23.tv/demo', note: '测试批注');
    final inbox = Directory('${root.path}/Inbox')..createSync();
    final input = File('${inbox.path}/${entry.id}.json');
    final original = jsonEncode(entry.toJson());
    input.writeAsStringSync(original);
    final ack = File('${root.path}/InboxReceipts/${entry.id}.ack');
    Future<String> run(String value) async {
      final process = await Process.start(args.single, [root.path]);
      process.stdin.write(value);
      await process.stdin.close();
      final message = await process.stdout.transform(utf8.decoder).join();
      final errors = await process.stderr.transform(utf8.decoder).join();
      if (await process.exitCode != 0) throw StateError(errors);
      print(message.trim());
      return message;
    }

    await run(
        jsonEncode({...jsonDecode(credential) as Map, 'sha256': '0' * 64}));
    check(calls == 0 && !ack.existsSync(), '证书指纹不符时没有提交');
    await run(credential);
    check(calls == 1 && !ack.existsSync(), '回执编号不符，保留原件');
    wrongReceipt = false;
    await run(credential);
    check(calls == 2 && ack.existsSync() && host.pending.length == 1,
        '相同编号补传后仅一条任务');
    await run(credential);
    check(calls == 2 && input.readAsStringSync() == original, '回执阻止重复上传，原件无改动');
    final next = Capture.fromShare('https://b23.tv/second');
    File('${inbox.path}/${next.id}.json')
        .writeAsStringSync(jsonEncode(next.toJson()));
    final other = Capture.fromShare('https://b23.tv/other');
    File('${inbox.path}/${other.id}.json')
        .writeAsStringSync(jsonEncode(other.toJson()));
    phone.importInbox(inbox);
    late String cancelled;
    onSubmit = (id) {
      onSubmit = null;
      cancelled = id == next.id ? other.id : next.id;
      phone.deletePending(cancelled);
    };
    await run(credential);
    check(calls == 3 && host.phase(cancelled) == null,
        '批量同步期间，手机上删除的下一条待处理任务不会再发送');
    final last = Capture.fromShare('https://b23.tv/last');
    File('${inbox.path}/${last.id}.json')
        .writeAsStringSync(jsonEncode(last.toJson()));
    server.revoke(client.deviceId);
    final blocked = await run(credential);
    check(calls == 3 && blocked.contains('拒绝'), '撤销后拒绝提交');
  } finally {
    await server?.close();
    phone.close();
    host.close();
    root.deleteSync(recursive: true);
  }
}
