import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/capture_shortcut.dart';
import 'package:inspiration_next/controller.dart';
import 'package:path/path.dart' as p;

const team = 'DEMO123456';
const base = 'com.inspirationinbox.inspirationNext';
const personal = {'team': team, 'bundle': '$base.$team'};
final bytes = Uint8List.fromList([
  ...ascii.encode('AEA1'),
  ...List.filled(120, 0),
]);

class _Loopback extends HttpOverrides {}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late List<MethodCall> calls;
  late Map<String, String> identity;
  late String result;

  setUp(() {
    root = Directory.systemTemp.createTempSync('inbox-add-shortcut-');
    identity = personal;
    result = 'opened';
    calls = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(native, (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'shortcutIdentity':
          return identity;
        case 'openCaptureShortcut':
        case 'exportCaptureShortcut':
          return result;
        default:
          throw StateError('unexpected: ${call.method}');
      }
    });
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(native, null);
    root.deleteSync(recursive: true);
  });

  test('仅传安装标识和固定模板请求，确认页、应用选择和文件导出均不表示已安装', () async {
    var received = 0;
    final setup = CaptureShortcut(root, native, (data) async {
      expect(data, {'op': 'shortcut', 'icon': 'app-v4', ...personal});
      received++;
      return {'file': base64Encode(bytes)};
    });
    final file = await setup.prepare();
    expect(file, bytes);
    final opened = await setup.present(file);
    expect(opened, contains('确认'));
    expect(opened, contains('无需替换'));
    result = 'choose';
    expect(await setup.present(await setup.prepare()), contains('选择'));
    result = 'export';
    expect(await setup.present(file, export: true), contains('文件'));
    expect(received, 1);
    expect(calls.map((c) => c.method), [
      'shortcutIdentity',
      'openCaptureShortcut',
      'shortcutIdentity',
      'openCaptureShortcut',
      'exportCaptureShortcut',
    ]);
    for (final c in calls.where((c) => c.method != 'shortcutIdentity')) {
      expect(c.arguments, bytes);
    }
    result = 'unsupported';
    await expectLater(setup.present(file), throwsStateError);
  });

  test('旧版图标缓存即使校验完整也不再导入，新版可离线复用', () async {
    final key = sha256.convert(utf8.encode('$team/$base.$team'));
    final legacy = [...bytes]..last = 123;
    final oldCache = File(p.join(root.path, 'capture-shortcut-v3-$key'));
    oldCache.writeAsBytesSync([...sha256.convert(legacy).bytes, ...legacy]);
    final oldMac = CaptureShortcut(root, native, (data) async {
      expect(data['icon'], 'app-v4');
      return {'error': 'invalid'};
    });
    await expectLater(
      oldMac.prepare(),
      throwsA(
        isA<StateError>().having((e) => e.message, '提示', contains('更新 Mac')),
      ),
    );
    expect(root.listSync().map((f) => f.path), [oldCache.path]);
    var requests = 0;
    final setup = CaptureShortcut(root, native, (data) async {
      expect(data['icon'], 'app-v4');
      requests++;
      return {'file': base64Encode(bytes)};
    });
    expect(await setup.prepare(), bytes);
    expect(
      File(p.join(root.path, 'capture-shortcut-v4-$key')).existsSync(),
      isTrue,
    );
    expect(await setup.prepare(), bytes);
    expect(requests, 1);
  });

  test('离线可重开同一确认文件，更换签名或文件损坏时不复用', () async {
    var count = 0;
    final setup = CaptureShortcut(root, native, (data) async {
      count++;
      return {'file': base64Encode(bytes)};
    });
    await setup.prepare();
    final saved = root.listSync().whereType<File>().single;
    final offline = CaptureShortcut(
      root,
      native,
      (_) async => throw const SocketException('offline'),
    );
    expect(await offline.prepare(), bytes);
    final contents = saved.readAsBytesSync();
    contents.last++;
    saved.writeAsBytesSync(contents);
    await expectLater(offline.prepare(), throwsA(isA<SocketException>()));
    await setup.prepare();
    identity = {'team': team, 'bundle': base};
    await setup.prepare();
    expect(count, 3);
    identity = {'team': 'OTHER01234', 'bundle': base};
    await expectLater(offline.prepare(), throwsA(isA<SocketException>()));
    identity = {'team': 'OTHER01234', 'bundle': '$base.$team'};
    await expectLater(setup.prepare(), throwsStateError);
    expect(count, 3);
  });

  test('拒绝空结果、未签名文件、超限文件以及 Windows 和旧版电脑错误，不打开空白编辑器', () async {
    for (final response in <Map<String, dynamic>>[
      {},
      {'ok': true},
      {'file': '@@'},
      {'file': base64Encode(ascii.encode('bplist00'))},
      {
        'file': base64Encode([...bytes, ...List.filled(128 * 1024, 0)]),
      },
      {'file': base64Encode(bytes), 'error': 'unauthorized'},
      for (final error in ['unsupported', 'busy', 'invalid', 'failed'])
        {'error': error},
    ]) {
      final setup = CaptureShortcut(root, native, (_) async => response);
      await expectLater(setup.prepare(), throwsStateError);
    }
    for (final status in [401, 403, 500]) {
      final setup = CaptureShortcut(
        root,
        native,
        (_) async => throw InboxTransportException(status),
      );
      await expectLater(setup.prepare(), throwsStateError);
    }
    expect(calls.every((call) => call.method == 'shortcutIdentity'), isTrue);
    expect(root.listSync(), isEmpty);
  });

  // Explicit opt-in only. macOS sends a fixed two-action dummy template to
  // Apple for verification. Never imports/runs it or uses any real identity.
  if (Platform.isMacOS &&
      Platform.environment['CHECK_SHORTCUT_SIGN'] == 'synthetic') {
    test('真实配对通道向 Mac 申请虚构身份的签名指令，验证回传与本地缓存，不提交收藏', () async {
      final desktop = Library.open(
        Directory('${root.path}/mac'),
        desktop: true,
      );
      final mac = LibraryModel(desktop, preview: true);
      final cert = File('${root.path}/temporary.pem'),
          key = File('${root.path}/temporary.key');
      await writeSelfSignedCertificate(certificate: cert, privateKey: key);
      final server = await InboxServer.start(
        certificatePem: cert,
        privateKeyPem: key,
        onSync: mac.receiveFromDevice,
      );
      try {
        expect(server.address.isLoopback, isTrue);
        await HttpOverrides.runWithHttpOverrides(() async {
          final client = await InboxClient.pair(server.issuePairingCode());
          final setup = CaptureShortcut(root, native, client.sync);
          final ready = await setup.prepare();
          expect(ready.length, greaterThan(512));
          expect(ascii.decode(ready.sublist(0, 4)), 'AEA1');
          expect(await setup.prepare(), ready);
          expect(calls.map((c) => c.method), [
            'shortcutIdentity',
            'shortcutIdentity',
          ]);
          expect(desktop.pending, isEmpty);
          expect(mac.items, isEmpty);
          print(
            'Signed shortcut returned: ${ready.length} bytes, no capture submitted',
          );
        }, _Loopback());
      } finally {
        await server.close();
        mac.dispose();
        desktop.close();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  }
}
