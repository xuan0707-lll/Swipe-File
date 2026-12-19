import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_device.dart';
import 'package:inspiration_next/iphone_install.dart';
import 'package:inspiration_next/iphone_signing.dart';
import 'package:path/path.dart' as p;

import 'iphone_install_test.dart' as fixture;

// cmd.exe built-ins only. No Apple software, credentials or sockets.
const _script = r'''@echo off
setlocal EnableExtensions DisableDelayedExpansion
if /i not "%APPDATA%"=="%CD%" exit /b 90
echo synthetic-private-diagnostic 1>&2
if "%~1"=="--swipe-login" goto login
if not "%~1 %~2 %~3"=="sign --apple-id --package" exit /b 91
if not "%~5 %~6"=="--udid 00000001-0000000000001234" exit /b 92
if not "%~7 %~8"=="--register-and-install --output" exit /b 93
if not "%RUST_LOG%"=="info" exit /b 94
echo ran>>attempts.txt
if not exist offline.flag goto success
echo os error 10060 1>&2
if exist denied.flag echo HTTP 403 forbidden
exit /b 1
:success
copy /b "%~4" "%~9" >nul || exit /b 95
echo Installation complete! 1>&2
exit /b 0
:login
if not "%~2"=="" exit /b 96
if exist denied.flag exit /b 10
exit /b 12
''';

String _hash(File f) => sha256.convert(f.readAsBytesSync()).toString();

class _Signer implements PersonalSigning {
  final Directory root;
  _Signer(this.root);

  File file(String name) => File(p.join(root.path, name));
  late final tool = file('fixture.cmd')
    ..writeAsStringSync(_script.replaceAll('\n', '\r\n'));
  late final ipa = file('input.ipa')..writeAsBytesSync(fixture.receipt());
  late final service = SidelightSigning(root);
  int get attempts => file('attempts.txt').readAsLinesSync().length;

  @override
  String get packageKey => _hash(ipa);
  @override
  Future<List<PhoneTarget>> discover() async => [fixture.one];
  @override
  Future<void> forget() async {}
  @override
  Future<DateTime> install(
    PhoneTarget phone, {
    required bool automatic,
    required void Function(String) report,
  }) async {
    // Seed the prior receipt. Every renewal uses the real process adapter.
    if (!automatic) return fixture.start.add(const Duration(days: 5));
    return service.runVerified(phone, tool, _hash(tool), ipa, packageKey);
  }
}

void main() {
  group('Windows signing subprocess', () {
    late Directory root;
    late _Signer signer;
    setUp(() {
      root = Directory.systemTemp.createTempSync('swipe-win-');
      signer = _Signer(root);
    });
    tearDown(() => root.deleteSync(recursive: true));

    test(
      'login uses only the fixed switch and suppresses diagnostics',
      () async {
        for (final denied in [false, true]) {
          if (denied) signer.file('denied.flag').createSync();
          await expectLater(
            signer.service.loginWithWindow(signer.tool, _hash(signer.tool)),
            throwsA(
              isA<InstallIssue>()
                  .having(
                    (e) => e.message,
                    'reason',
                    contains(denied ? '账户或密码' : '网络'),
                  )
                  .having(
                    (e) => e.message,
                    'diagnostic',
                    isNot(contains('synthetic-private')),
                  ),
            ),
          );
        }
        expect(
          root.listSync().map((f) => p.basename(f.path)),
          unorderedEquals(['fixture.cmd', 'denied.flag']),
        );
      },
    );

    for (final denied in [false, true]) {
      test('timeout recovery after restart, account refusal=$denied', () async {
        var now = fixture.start;
        IphoneInstall open() => IphoneInstall(root, signer, clock: () => now);
        var model = open();
        addTearDown(() => model.dispose());
        await model.run(enableAfter: true);
        final original = fixture.start.add(const Duration(days: 5));
        expect(model.expires, original);
        final offline = signer.file('offline.flag')..createSync();
        if (denied) signer.file('denied.flag').createSync();
        now = now.add(const Duration(days: 2));
        await model.check();
        expect(signer.attempts, 1);
        expect(model.expires, original);
        expect(model.paused, denied);
        expect(model.status, isNot(contains('synthetic-private')));
        model.dispose();
        offline.deleteSync();
        if (denied) signer.file('denied.flag').deleteSync();
        now = now.add(const Duration(minutes: 15));
        model = open();
        await model.check();
        expect(signer.attempts, denied ? 1 : 2);
        expect(model.paused, denied);
        expect(
          model.expires,
          denied ? original : DateTime.utc(2026, 12, 25, 9, 30),
        );
        final receipt = signer.file('receipt.json').readAsStringSync();
        expect(receipt, isNot(contains(fixture.one.serial)));
        expect(receipt, isNot(contains('synthetic-private')));
        expect(
          root.listSync().map((f) => p.basename(f.path)),
          unorderedEquals([
            'fixture.cmd',
            'input.ipa',
            'attempts.txt',
            'receipt.json',
          ]),
        );
      });
    }
  }, skip: !Platform.isWindows);
}
