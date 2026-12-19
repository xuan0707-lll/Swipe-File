import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';

// Widget tests replace HttpClient with a synthetic 400. Use Dart's original
// TLS client only for our own loopback server, preserving certificate pinning.
class _LocalTls extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('电脑即时确认手机收藏，自动转写并刷新文案库，重复投递不重复处理', () async {
    final tmp = Directory.systemTemp.createTempSync('inspiration-receive-');
    final library = Library.open(Directory('${tmp.path}/Mac'), desktop: true);
    final phone = Library.open(Directory('${tmp.path}/iPhone'), desktop: false);
    final permit = Completer<void>();
    final ready = Completer<Entry>();
    final speech = Platform.environment['CHECK_SWIFT_ONE_TAP'];
    var starts = 0;
    final model = LibraryModel(
      library,
      processor: (entry) async {
        starts++;
        await permit.future;
        if (speech != null) {
          return LocalWorker(
            File('ios/Checks/speech.py').absolute.path,
            python: '/usr/bin/python3',
          ).call(entry);
        }
        return {
          'status': 'ready',
          'title': '联调',
          'markdown': '## 视频口播全文\n\n这是转写后的正文。\n',
        };
      },
    );
    model.addListener(() {
      if (!ready.isCompleted && model.items.any((row) => !row.pending)) {
        ready.complete(model.items.firstWhere((row) => !row.pending));
      } else if (!ready.isCompleted &&
          library.pending.any((row) => row['phase'] == 'retry')) {
        ready.completeError(StateError('测试处理失败，任务已保留。'));
      }
    });
    InboxServer? server;
    try {
      const link = 'https://www.bilibili.com/video/BV1xx411c7mD';
      late final Capture item;
      if (speech == null) {
        item = Capture.fromShare('复制 $link 到 App 查看。');
        final response = await model.receiveFromDevice({
          'v': 1,
          'op': 'submit',
          'entry': item.toJson(),
        });
        expect(response['phase'], 'queued');
      } else {
        final cert = File('${tmp.path}/temporary.pem'),
            key = File('${tmp.path}/private.pem');
        final r = await Process.run('/usr/bin/openssl', [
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
        expect(r.exitCode, 0);
        server = await InboxServer.start(
          certificatePem: cert,
          privateKeyPem: key,
          onSync: model.receiveFromDevice,
        );
        expect(server.address.isLoopback, isTrue);
        final code = server.issuePairingCode();
        final client = await HttpOverrides.runWithHttpOverrides(
          () => InboxClient.pair(code),
          _LocalTls(),
        );
        final inbox = Directory('${tmp.path}/Inbox')..createSync();
        final proc = await Process.start(speech, [
          tmp.path,
          '测试 $link 其他文字不得进入正文',
        ]);
        proc.stdin.write(client.exportCredential());
        await proc.stdin.close();
        final message = (await proc.stdout.transform(utf8.decoder).join())
            .trim();
        final errors = await proc.stderr.transform(utf8.decoder).join();
        expect(await proc.exitCode, 0, reason: errors);
        expect(message, '已入库，正在转写');
        final source = inbox.listSync().whereType<File>().single;
        item = Capture.fromJson(jsonDecode(source.readAsStringSync()));
        expect(item.url, link);
        expect(phone.importInbox(inbox).added, 1);
      }
      // No calls to processNext from this test. It must have started on receipt.
      expect(starts, 1);
      expect(model.items.single.pending, isTrue);
      expect(model.connected, isTrue);
      await model.receiveFromDevice({
        'v': 1,
        'op': 'submit',
        'entry': item.toJson(),
      });
      expect(starts, 1);
      permit.complete();
      final entry = await ready.future.timeout(const Duration(seconds: 60));
      expect(entry.id, item.key);
      expect(
        File(library.get(entry.id)!.path).readAsStringSync(),
        entry.markdown,
      );
      expect(entry.body, isNot(contains('其他文字')));
      expect(model.items.length, 1);
      expect(library.pending, isEmpty);
      if (speech != null) {
        expect(entry.body, contains('采访'));
        expect(entry.markdown, contains('Whisper'));
        await phone.sync(model.receiveFromDevice);
        expect(phone.pending, isEmpty);
        expect(phone.get(entry.id)?.text, entry.body);
        print('Swift 快捷动作 → HTTPS → Mac 自动唤起本地 Whisper → Markdown → 手机取回成功。');
      }
      expect(starts, 1);
    } finally {
      await server?.close();
      model.dispose();
      library.close();
      phone.close();
      tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));
}
