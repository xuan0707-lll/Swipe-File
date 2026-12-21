import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_device.dart';
import 'package:inspiration_next/iphone_install.dart';
import 'package:inspiration_next/iphone_panel.dart';
import 'package:inspiration_next/iphone_signing.dart';

const one = PhoneTarget('00000001-0000000000001234', usb: true);
const other = PhoneTarget('00000001-0000000000004567', usb: true);
const wifi = PhoneTarget('00000001-0000000000001234', usb: false);
final start = DateTime.utc(2026, 12, 19, 9, 30);

class _Fake implements PersonalSigning {
  @override
  String packageKey = '1' * 64;
  List<PhoneTarget> phones = [one];
  DateTime expiry = start.add(const Duration(days: 7));
  int checks = 0;
  int attempts = 0;
  int removals = 0;
  InstallIssue? error;
  @override
  Future<List<PhoneTarget>> discover() async {
    checks++;
    return phones;
  }

  @override
  Future<void> forget() async {
    removals++;
  }

  @override
  Future<DateTime> install(
    PhoneTarget target, {
    required bool automatic,
    required void Function(String) report,
  }) async {
    attempts++;
    expect(target.key, one.key);
    if (error != null) throw error!;
    return expiry;
  }
}

Uint8List receipt({bool extension = true}) {
  final files = Archive();
  void add(String name, String id, int day) {
    final profile = utf8.encode(
      'binary<plist version="1.0"><dict>'
      '<key>ExpirationDate</key><date>2026-12-${day}T09:30:00Z</date>'
      '<key>ProvisionedDevices</key><array><string>${one.serial}</string></array>'
      '<key>Entitlements</key><dict><key>application-identifier</key>'
      '<string>ABCDEFGHIJ.com.inspirationinbox.inspirationNext.ABCDEFGHIJ$id</string>'
      '</dict></dict></plist>binary',
    );
    files.addFile(
      ArchiveFile(
        'Payload/Runner.app/${name}embedded.mobileprovision',
        profile.length,
        profile,
      ),
    );
  }

  add('', '', 26);
  if (extension) add('PlugIns/InspirationControl.appex/', '.Control', 25);
  return Uint8List.fromList(ZipEncoder().encode(files)!);
}

void main() {
  late Directory dir;
  late IphoneInstall model;
  late _Fake fake;
  late DateTime now;
  IphoneInstall create() => IphoneInstall(dir, fake, clock: () => now);
  setUp(() {
    dir = Directory.systemTemp.createTempSync('iphone-install-test-');
    now = start;
    fake = _Fake();
    model = create();
  });
  tearDown(() {
    model.dispose();
    dir.deleteSync(recursive: true);
  });
  test('未选择安装或只手动安装时，重启不扫描手机、不自动续签', () async {
    model.start();
    await model.check();
    expect(fake.checks, 0);
    await model.run();
    now = now.add(const Duration(days: 8));
    model.dispose();
    model = create()..start();
    await model.check();
    expect(fake.checks, 1);
    expect(fake.attempts, 1);
    expect(
      dir.listSync().whereType<File>().single.readAsStringSync(),
      isNot(contains(one.serial)),
    );
  });
  test('首次要求唯一 USB 目标，不会默认安装到另一台手机', () async {
    for (final phones in [
      [one, other],
      [wifi],
      <PhoneTarget>[],
    ]) {
      fake.phones = phones;
      await model.run(enableAfter: true);
    }
    expect(fake.attempts, 0);
    expect(model.automatic, false);
    expect(model.installed, false);
  });
  test('错误不会记为成功，不因重试而自动开启', () async {
    fake.error = const InstallIssue('验证未通过');
    await model.run(enableAfter: true);
    expect(model.status, '验证未通过');
    expect(model.installed || model.automatic, false);
    expect(dir.listSync(), isEmpty);
  });
  test('重开后按真实到期日提前三天尝试，只认原手机，断线后可补签且不并发', () async {
    await model.run(enableAfter: true);
    model.dispose();
    model = create();
    now = now.add(const Duration(days: 3, hours: 23));
    await model.check();
    expect(fake.checks, 1);
    now = now.add(const Duration(hours: 1));
    fake.phones = [other];
    await model.check();
    expect(fake.attempts, 1);
    expect(model.paused, false);
    fake.phones = [other, wifi];
    fake.expiry = now.add(const Duration(days: 7));
    await Future.wait([model.check(), model.check()]);
    expect(fake.attempts, 2);
    expect(model.expires, fake.expiry);
    expect(model.attention, false);
    model.setAutomatic(false);
    now = now.add(const Duration(days: 8));
    await model.check();
    expect(fake.attempts, 2);
  });
  test('和上次同样的日期不算续签成功，自动重试暂停且重启仍生效', () async {
    await model.run(enableAfter: true);
    now = now.add(const Duration(days: 4));
    await model.check();
    expect(model.paused, true);
    expect(model.status, contains('没有延长'));
    model.dispose();
    model = create()..start();
    await model.check();
    expect(fake.attempts, 2);
    await model.forget();
    expect(fake.removals, 1);
    expect(dir.listSync(), isEmpty);
  });
  test('电脑端包含新版安装包时，开启自动续签会在未到期前也自动同步更新', () async {
    await model.run(enableAfter: true);
    model.dispose();
    fake.packageKey = '2' * 64;
    now = now.add(const Duration(days: 1));
    model = create()..start();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(model.paused, false);
    expect(fake.attempts, 2);
    expect(model.status, 'iPhone 已同步更新到新版。');
  });
  test('校验手机和两个授权文件，使用较早到期时间', () {
    expect(
      installedExpiry(receipt(), one.serial),
      DateTime.utc(2026, 12, 25, 9, 30),
    );
    expect(
      () => installedExpiry(receipt(), other.serial),
      throwsFormatException,
    );
    expect(
      () => installedExpiry(receipt(extension: false), one.serial),
      throwsFormatException,
    );
  });
  test('本机设备服务重复报告时优先 USB，排除异常标识', () {
    String row(String uid, String kind) =>
        '<dict><key>Properties</key><dict><key>ConnectionType</key><string>$kind</string><key>SerialNumber</key><string>$uid</string></dict></dict>';
    final phones = parsePhoneList(
      '<plist><dict><key>DeviceList</key><array>'
      '${row(one.serial, "Network")}${row(one.serial, "USB")}${row("unknown", "USB")}</array></dict></plist>',
    );
    expect(phones.single.usb, true);
    expect(phones.single.key, one.key);
  });
  test('旧版登录资料、明文私钥和伪造的保险库都阻止续签，保留原文件等待本人清除', () async {
    final service = SidelightSigning(dir);
    for (final name in [
      'accounts.json',
      'keys/TEAM/key.pem',
      'accounts.vault',
    ]) {
      final file = File('${dir.path}/Sidelight/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync('dummy data');
      await expectLater(service.checkStorage(), throwsA(isA<InstallIssue>()));
      expect(file.readAsStringSync(), 'dummy data');
      file.deleteSync();
    }
    await service.checkStorage();
  });
  test('不执行被替换的程序，登录时不把密码传入命令行', () async {
    final file = File('${dir.path}/test')..writeAsStringSync('test');
    final expected = sha256.convert(utf8.encode('test')).toString();
    expect(await SidelightSigning.matches(file, expected), true);
    file.writeAsStringSync('changed');
    expect(await SidelightSigning.matches(file, expected), false);
  });
  test('图形验证只给签名组件发送固定开关，凭据由独立窗口处理', () async {
    final root = Directory("${dir.path}/中文 a'b")..createSync();
    final tool = File('${root.path}/test signer');
    final service = SidelightSigning(root);
    Future<void> login(String action, {String? expected}) async {
      tool.writeAsStringSync(
        r'''#!/bin/sh
set -eu
[ "$#" = 1 ] && [ "$1" = --swipe-login ] || exit 35
[ . -ef "$XDG_CONFIG_HOME" ] || exit 36
if read -r input; then exit 37; fi
echo 'untrusted-diagnostic-do-not-display' >&2
''' +
            action +
            '\n',
      );
      await Process.run('/bin/chmod', ['700', tool.path]);
      await service.loginWithWindow(
        tool,
        expected ?? sha256.convert(tool.readAsBytesSync()).toString(),
      );
    }

    for (final row in {
      'exit 2': '取消',
      'exit 10': '账户或密码',
      'exit 11': '锁定',
      'exit 12': '网络',
      'exit 13': '验证码',
      'exit 14': '加密',
      'exit 0': '未确认',
      'exit 73': '未完成',
    }.entries) {
      await expectLater(
        login(row.key),
        throwsA(
          isA<InstallIssue>()
              .having((e) => e.message, '说明', contains(row.value))
              .having(
                (e) => e.message,
                '不显示工具输出',
                isNot(contains('untrusted-diagnostic')),
              ),
        ),
      );
    }
    await expectLater(
      login('touch marker', expected: 'invalid'),
      throwsA(isA<InstallIssue>()),
    );
    expect(File('${root.path}/marker').existsSync(), false);
    await expectLater(
      login('mkdir -p Sidelight; echo data > Sidelight/accounts.vault'),
      throwsA(isA<InstallIssue>()),
    );
    File('${root.path}/Sidelight/accounts.vault').deleteSync();
    await login(r'''mkdir -p Sidelight
printf 'SWIPE-VAULT\001simulated-ciphertext' > Sidelight/accounts.vault''');
    expect(root.listSync().where((f) => f.path.endsWith('.command')), isEmpty);
  }, skip: Platform.isWindows);
  test('本地进程仅向指定手机发送本包，安装回执与输出包缺一不可', () async {
    final service = SidelightSigning(dir);
    final ipa = File('${dir.path}/测试 input.ipa')..writeAsBytesSync(receipt());
    final tool = File('${dir.path}/mock tool');
    String hash(File file) => sha256.convert(file.readAsBytesSync()).toString();
    Future<DateTime> run(String outcome) async {
      tool.writeAsStringSync(
        r'''#!/bin/sh
set -eu
[ "$#" -eq 9 ] && [ "$1" = sign ] && [ "$2" = --apple-id ] || exit 10
[ "$3" = --package ] && [ "$5" = --udid ] && [ "$6" = 00000001-0000000000001234 ] || exit 11
[ "$7" = --register-and-install ] && [ "$8" = --output ] || exit 12
[ -n "$XDG_CONFIG_HOME" ] || exit 13
[ "$RUST_LOG" = info ] || exit 14
''' +
            outcome,
      );
      expect((await Process.run('/bin/chmod', ['700', tool.path])).exitCode, 0);
      return service.runVerified(one, tool, hash(tool), ipa, hash(ipa));
    }

    const success = 'echo "Installation complete!" >&2\n';
    const copy =
        r'/bin/cp "$4" "$9"'
        '\n';
    expect(await run(success + copy), DateTime.utc(2026, 12, 25, 9, 30));
    for (final result in [success, copy, success + copy + 'exit 7']) {
      await expectLater(run(result), throwsA(isA<InstallIssue>()));
    }
    const offline = 'echo "connection refused" >&2\nexit 1';
    Matcher mayRetry(bool value) => throwsA(
      isA<InstallIssue>().having((e) => e.retry, 'automatic retry', value),
    );
    await expectLater(run(offline), mayRetry(true));
    const transport = 'echo "Anisette error: Request Error error sending request for url" >&2\nexit 1';
    await expectLater(run(transport), mayRetry(true));
    await expectLater(run('echo "HTTP 403"\n' + transport), mayRetry(false));
    await expectLater(run('echo "Installing to device: test"\n' + transport), mayRetry(false));
    const gateway =
        'echo "Anisette error: Request Error error decoding response body" >&2\nexit 1';
    await expectLater(run(gateway), mayRetry(true));
    for (final prefix in [
      'echo "HTTP 401"\n',
      'echo "HTTP 403"\n',
      'echo "HTTP 429"\n',
      'echo "Installing to device: test"\n',
      'echo "session has expired"\n',
      success,
      copy,
    ]) {
      await expectLater(run(prefix + gateway), mayRetry(false));
    }
    await expectLater(
      run('echo "error decoding response body" >&2\nexit 1'),
      mayRetry(false),
    );
    const unlinked = 'echo "Device ID sample not found" >&2\nexit 1';
    await expectLater(run(unlinked), mayRetry(true));
    await expectLater(
      run('echo "Installing to device: test"\n' + unlinked),
      mayRetry(false),
    );
    await expectLater(
      run('echo "limit on certificates" >&2\nexit 1'),
      throwsA(
        isA<InstallIssue>().having((e) => e.message, '说明', contains('证书额度')),
      ),
    );
    for (final prefix in [
      'echo "Installing to device: test"\n',
      'echo "session has expired"\n',
      'echo "HTTP 429"\n',
      'echo "certificate has been revoked"\n',
      success,
      copy,
    ]) {
      await expectLater(run(prefix + offline), mayRetry(false));
    }
    await expectLater(
      service.runVerified(one, tool, '0' * 64, ipa, hash(ipa)),
      throwsA(isA<InstallIssue>()),
    );
    expect(dir.listSync().whereType<Directory>(), isEmpty);
  }, skip: Platform.isWindows);
  testWidgets('仅查看引导不会触发安装，勾选同意后才可操作', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: IphoneInstallButton(model))),
    );
    await tester.tap(find.text('安装 iPhone 测试版'));
    await tester.pumpAndSettle();
    final scope = find.textContaining('安卓和只用电脑的用户可直接跳过');
    expect(scope, findsOneWidget);
    expect(
      tester.getTopLeft(scope).dy,
      lessThan(tester.getTopLeft(find.textContaining('用数据线连接')).dy),
    );
    final button = find.widgetWithText(FilledButton, '开始安装');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    expect(fake.checks, 0);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });
}
