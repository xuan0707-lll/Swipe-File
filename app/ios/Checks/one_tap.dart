import 'dart:convert';
import 'dart:io';
import 'package:inspiration_core/inspiration_core.dart';

void check(bool success, String title) {
  if (!success) throw StateError(title);
  print('PASS $title');
}

Future<void> main(List<String> args) async {
  const url = 'https://www.bilibili.com/video/BV1xx411c7mD';
  const share = '分享文字 $url 额外的内容不应发送。';
  final root = Directory.systemTemp.createTempSync('one-tap-ios-');
  final inbox = Directory('${root.path}/Inbox')..createSync();
  final mac = Library.open(Directory('${root.path}/Mac'), desktop: true);
  final phone = Library.open(Directory('${root.path}/Phone'), desktop: false);
  InboxServer? server;
  final requests = <Capture>[];

  Future<String> send(String credential, [String text = share]) async {
    final proc = await Process.start(args.single, [root.path, text]);
    proc.stdin.write(credential);
    await proc.stdin.close();
    final output = await proc.stdout.transform(utf8.decoder).join();
    final errors = await proc.stderr.transform(utf8.decoder).join();
    if (await proc.exitCode != 0) throw StateError(errors);
    return output.trim();
  }

  bool ack(int index) =>
      File('${root.path}/InboxReceipts/${requests[index].id}.ack').existsSync();
  try {
    final meta = (await send('', '--metadata')).split('\n');
    check(
      meta.length == 3 &&
          meta[0] == '灵感库' &&
          meta[1].isNotEmpty &&
          meta[1].length <= 30 &&
          !meta[1].contains('\u300C') &&
          meta[2] == 'false',
      '动作名为灵感库，描述一句话，运行时不打开 App',
    );
    check(
      (await send('', '')).startsWith('failure: 剪贴板') &&
          inbox.listSync().isEmpty,
      '剪贴板为空时动作必须失败，不能让快捷指令显示成功',
    );
    check(
      (await send('', '任意文字')).startsWith('failure: 请复制') &&
          inbox.listSync().isEmpty,
      '剪贴板没有可识别链接时动作必须失败',
    );
    final cert = File('${root.path}/temporary.pem');
    final key = File('${root.path}/temporary.key');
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
      cert.path,
    ]);
    if (pem.exitCode != 0) throw StateError('生成临时证书失败');
    String? simulated;
    server = await InboxServer.start(
      certificatePem: cert,
      privateKeyPem: key,
      onSync: (packet) async {
        if (packet['op'] != 'submit') throw StateError('仅允许提交');
        requests.add(Capture.fromJson(packet['entry'] as Map<String, dynamic>));
        final reply = await mac.serve(packet);
        if (simulated == 'wrong') return {...reply, 'id': 'other'};
        if (simulated != null) return {...reply, 'phase': simulated};
        return reply;
      },
    );
    final client = await InboxClient.pair(server.issuePairingCode());
    final credential = client.exportCredential();
    check(
      await send(credential, '--blocked') == 'cannot-save' &&
          inbox.listSync().isEmpty &&
          requests.isEmpty,
      '手机无法写入时动作失败，不发出成功回调，也不提交到电脑',
    );
    check(
      await send(credential, '--verify') == '快捷收藏验证成功' &&
          inbox.listSync().isEmpty &&
          requests.isEmpty,
      '快捷指令验证需要真实配对和有效的一次性验证文字，不入库也不提交电脑',
    );
    final response = await send(credential);
    check(
      response == '已入库，正在排队' &&
          requests.length == 1 &&
          requests.single.url == url &&
          requests.single.note.isEmpty &&
          ack(0) &&
          mac.pending.length == 1,
      '真实 HTTPS 优先提交新收藏，记录电脑回执',
    );
    final source = File('${inbox.path}/${requests.first.id}.json');
    check(
      source.existsSync() && !source.readAsStringSync().contains('额外'),
      '保存原件且不记录分享文字',
    );
    final worker = LocalWorker(
      File('worker/process.py').absolute.path,
      fixture: true,
      python: '/usr/bin/python3',
    );
    await mac.processNext(worker.call);
    final doc = mac.get(requests.single.key);
    check(
      doc != null &&
          doc.text.isNotEmpty &&
          File(doc.path).readAsStringSync() == doc.markdown &&
          mac.phase(requests.single.id) == 'ready',
      'Mac 处理离线字幕样本并生成可读 Markdown 文件',
    );
    simulated = 'wrong';
    check((await send(credential)).contains('没有确认') && !ack(1), '错误编号不记成功');
    simulated = 'ready';
    check((await send(credential)).contains('生成') && ack(2), '正确识别已完成回执');
    check(
      requests.length == 4 && requests[1].id == requests.last.id && ack(3),
      '新收藏成功后按原编号补传上次缺少回执的收藏',
    );
    simulated = 'retry';
    check((await send(credential)) == '已入库，等待重试' && ack(4), '准确提示待重试');
    simulated = 'other';
    check((await send(credential)).contains('没有确认') && !ack(5), '未知状态不记成功');
    simulated = null;
    final offline = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final unreachable = jsonEncode({
      ...jsonDecode(credential) as Map,
      'port': offline.port,
    });
    await offline.close();
    const links = [
      'https://v.douyin.com/demo1/',
      'https://xhslink.com/a/demo2',
      'https://b23.tv/demo3',
    ];
    for (final link in links) {
      check(
        (await send(unreachable, link)) == '已保存到手机，等待同步',
        '电脑离线时先存手机，返回等待同步',
      );
    }
    phone.importInbox(inbox);
    final saved = phone.pending
        .map((row) => Capture.fromJson(jsonDecode(row['payload'])))
        .where((item) => links.contains(item.url))
        .toList();
    check(
      saved.length == 3 && saved.map((item) => item.id).toSet().length == 3,
      '三次独立的离线快捷指令都能从手机待处理中读到',
    );
    const newLink = 'https://b23.tv/new';
    await send(credential, newLink);
    check(
      requests[6].url == newLink &&
          requests[7].id == requests[5].id &&
          requests.skip(8).map((e) => e.url).join(',') == links.join(',') &&
          saved.every((item) => mac.phase(item.id) == 'queued'),
      '下次在手机收藏时，当前链接优先，旧队列从最早未确认的一条依次补发',
    );
    final total = requests.length;
    await send(credential, 'https://b23.tv/next');
    check(requests.length == total + 1, '已收到回执的离线收藏不会反复发送');
    check(await send(unreachable, '--retry') == 'done', '已全部确认后无需唤醒电脑');
    for (var i = 0; i < 27; i++) {
      final item = Capture.fromShare('https://b23.tv/batch$i');
      File(
        '${inbox.path}/${item.id}.json',
      ).writeAsStringSync(jsonEncode(item.toJson()));
    }
    check(
      await send('', '--retry') == 'done' &&
          await send(unreachable, '--retry') == 'retry',
      '无配对时无需重复调度，电脑离线且有未提交的任务时保留重试',
    );
    final batchStart = requests.length;
    check(
      await send(credential, '--retry') == 'retry' &&
          requests.length == batchStart + 25 &&
          await send(credential, '--retry') == 'done' &&
          requests.length == batchStart + 27 &&
          requests.skip(batchStart).map((e) => e.id).toSet().length == 27,
      '后台唤醒按批补传，剩余两条在下次运行时接续，没有重复投递',
    );
    await send(unreachable, 'https://b23.tv/revoked');
    server.revoke(client.deviceId);
    check(
      await send(credential, '--retry') == 'done' &&
          requests.length == batchStart + 27,
      '电脑解除配对后后台不再重复唤醒',
    );
    await server.close();
    server = null;
    final count = inbox.listSync().length;
    check(
      await send('') == 'pair-first' &&
          await send('invalid') == 'pair-first' &&
          inbox.listSync().length == count,
      '未配对或凭据无效时，不能绕过引导保存链接',
    );
    check(
      (await send('locked')).contains('解锁') &&
          inbox.listSync().length == count + 1,
      '已配对且暂时无法读取凭据时保留本次收藏',
    );
  } finally {
    await server?.close();
    phone.close();
    mac.close();
    root.deleteSync(recursive: true);
  }
}
