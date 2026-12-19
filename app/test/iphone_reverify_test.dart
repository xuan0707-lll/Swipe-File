import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_install.dart';
import 'package:inspiration_next/iphone_signing.dart';
import 'package:path/path.dart' as p;
import 'iphone_schedule_test.dart' as simulation;

class _Account extends simulation.Mirror implements AccountRevalidation {
  _Account(super.clock);
  bool cancel = false;
  int prompts = 0;
  @override
  Future<void> verifyOriginalAccount() async {
    prompts++;
    if (cancel) throw const InstallIssue('已取消验证');
    problem = null;
  }

  @override
  Future<void> forget() async => fail('never clear keys to sign in again');
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync());
  tearDown(() => root.deleteSync(recursive: true));

  test('临时故障自动等待，身份失效才提示，取消后可手动恢复且不会清除签名资料', () async {
    var now = simulation.t0;
    final signer = _Account(() => now);
    IphoneInstall open() => IphoneInstall(root, signer, clock: () => now);
    var model = open();
    await model.run(enableAfter: true);
    final original = model.expires;
    now = now.add(const Duration(days: 5));
    signer.problem = const InstallIssue(
      '502',
      retry: true,
      canRevalidate: true,
    );
    await model.check();
    expect(model.paused, isFalse);
    expect(model.canRevalidate, isFalse);
    await model.run();
    expect(model.canRevalidate, isTrue);
    signer.problem = const InstallIssue('会话已过期', canRevalidate: true);
    await model.check();
    expect(model.paused, isTrue);
    expect(signer.prompts, 0);
    model.dispose();
    model = open();
    expect(model.canRevalidate, isTrue);
    signer.cancel = true;
    await model.verifyAndRenew();
    expect(model.status, contains('取消'));
    expect(model.expires, original);
    expect(model.paused, isTrue);
    signer.cancel = false;
    await model.verifyAndRenew();
    expect(signer.prompts, 2);
    expect(model.canRevalidate, isFalse);
    expect(model.paused, isFalse);
    expect(model.expires!.isAfter(original!), isTrue);
    expect(model.automatic, isTrue);
    model.dispose();
  });

  test('原账户验证必须由独立窗口执行，团队不匹配时保留原文件', () async {
    final home = Directory(p.join(root.path, 'Sidelight'))..createSync();
    final vault = File(p.join(home.path, 'accounts.vault'));
    final bytes = [...ascii.encode('SWIPE-VAULT'), 1, 3, 4];
    vault.writeAsBytesSync(bytes);
    final signer = SidelightSigning(root);
    final tool = File(p.join(root.path, 'verify'))
      ..writeAsStringSync(r'''#!/bin/sh
[ "$#" = 1 ] && [ "$1" = --swipe-revalidate ] || exit 35
exit 17
''');
    await Process.run('chmod', ['700', tool.path]);
    final hash = sha256.convert(tool.readAsBytesSync()).toString();
    await expectLater(
      signer.loginWithWindow(tool, hash, revalidate: true),
      throwsA(
        isA<InstallIssue>().having(
          (e) => e.message,
          'mismatch',
          contains('个人团队'),
        ),
      ),
    );
    expect(vault.readAsBytesSync(), bytes);
    // Closing a native window can exit 0 without saving a new session.
    tool.writeAsStringSync('#!/bin/sh\nexit 0\n');
    await expectLater(
      signer.loginWithWindow(
        tool,
        sha256.convert(tool.readAsBytesSync()).toString(),
        revalidate: true,
      ),
      throwsA(
        isA<InstallIssue>().having(
          (e) => e.message,
          'unchanged',
          contains('未确认账户重新验证成功'),
        ),
      ),
    );
    expect(vault.readAsBytesSync(), bytes);
  }, skip: Platform.isWindows);
}
