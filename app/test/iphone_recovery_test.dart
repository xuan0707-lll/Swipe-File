import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_device.dart';
import 'package:inspiration_next/iphone_install.dart';
import 'package:inspiration_next/iphone_signing.dart';

// Real scheduler, subprocess and archive reader with a local signing stand-in.
// Time is virtual. Socket failures and independent recovery probes are real.
const phoneFixture = PhoneTarget('00000001-0000000000001234', usb: true);

class Pulse implements Timer {
  final void Function(Timer) fire;
  Pulse(this.fire);
  @override
  bool isActive = true;
  @override
  int tick = 0;
  @override
  void cancel() {
    isActive = false;
  }

  void once() {
    if (isActive) {
      tick++;
      fire(this);
    }
  }
}

class Sim implements PersonalSigning {
  final Directory base;
  Sim(this.base);
  final origin = DateTime.utc(2026, 12, 18, 9, 30);
  late DateTime now = origin;
  late int port;
  HttpServer? server;
  int calls = 0;
  String response = 'success';
  final pulses = <Pulse>[];
  late final File tool = File('${base.path}/local_signer.py');
  late final File ipa = File('${base.path}/dummy.ipa')
    ..writeAsStringSync('fixture');
  late final File outcome = File('${base.path}/outcome');
  @override
  String get packageKey => sha256.convert(ipa.readAsBytesSync()).toString();
  @override
  Future<List<PhoneTarget>> discover() async => [phoneFixture];
  @override
  Future<void> forget() async {}
  @override
  Future<DateTime> install(
    PhoneTarget phone, {
    required bool automatic,
    required void Function(String) report,
  }) async {
    calls++;
    if (outcome.existsSync()) outcome.deleteSync();
    try {
      final val = await SidelightSigning(base).runVerified(
        phone,
        tool,
        sha256.convert(tool.readAsBytesSync()).toString(),
        ipa,
        packageKey,
      );
      print(
        '${now.toIso8601String()} auto=$automatic received and validated both profiles: $val',
      );
      return val;
    } on InstallIssue catch (err) {
      final signal = outcome.existsSync()
          ? outcome.readAsStringSync()
          : 'unavailable';
      print(
        '${now.toIso8601String()} auto=$automatic signal=$signal retryFromApp=${err.retry} reason=${err.message}',
      );
      rethrow;
    }
  }

  List<int> profiles() {
    final a = Archive();
    for (final addon in [false, true]) {
      final id =
          'ABCDEFGHIJ.com.inspirationinbox.inspirationNext.ABCDEFGHIJ${addon ? ".Control" : ""}';
      final expires = (response == 'unchanged' ? origin : now).add(
        const Duration(days: 7),
      );
      final content = utf8.encode(
        'fake<plist version="1.0"><dict><key>ExpirationDate</key><date>${expires.toIso8601String()}</date><key>ProvisionedDevices</key><array><string>${phoneFixture.serial}</string></array><key>Entitlements</key><dict><key>application-identifier</key><string>$id</string></dict></dict></plist>end',
      );
      final prefix = addon ? 'PlugIns/InspirationControl.appex/' : '';
      a.addFile(
        ArchiveFile(
          'Payload/Runner.app/${prefix}embedded.mobileprovision',
          content.length,
          content,
        ),
      );
    }
    return ZipEncoder().encode(a)!;
  }

  Future<void> serve([int p = 0]) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, p);
    server = http;
    port = http.port;
    http.listen((req) async {
      if (req.uri.path == '/probe') {
        req.response.write('recovered');
      } else if (response == 'gateway') {
        req.response.statusCode = 502;
        req.response.write('Bad Gateway');
      } else if (response == 'auth') {
        req.response.statusCode = 401;
      } else {
        req.response.add(profiles());
      }
      await req.response.close();
    });
  }

  Future<void> offline() async {
    await server?.close(force: true);
    server = null;
  }

  Future<void> restore() async {
    await serve(port);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final res = await (await client.getUrl(
        Uri.parse('http://127.0.0.1:$port/probe'),
      )).close();
      expect(await utf8.decoder.bind(res).join(), 'recovered');
      print(
        '${now.toIso8601String()} loopback endpoint restored, independent probe=200',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> init() async {
    await serve();
    tool.writeAsStringSync('''#!/usr/bin/python3
import http.client,sys,pathlib
a=sys.argv[1:]
assert len(a)==9 and a[0:3]==['sign','--apple-id','--package'] and a[4:8]==['--udid','${phoneFixture.serial}','--register-and-install','--output']
outcome=pathlib.Path('outcome')
try:
    client=http.client.HTTPConnection("127.0.0.1", $port,timeout=3)
    client.request('GET','/sign')
    res=client.getresponse()
    if res.status==502:
        assert res.read()==b'Bad Gateway'
        outcome.write_text('HTTP502')
        print('Anisette error: Request Error error decoding response body',file=sys.stderr)
        sys.exit(1)
    if res.status==401:
        outcome.write_text('HTTP401')
        print('session has expired',file=sys.stderr)
        sys.exit(1)
    assert res.status==200
    pathlib.Path(a[8]).write_bytes(res.read())
    print('Installation complete!',file=sys.stderr)
except OSError as error:
    outcome.write_text(type(error).__name__)
    print(error,file=sys.stderr)
    sys.exit(1)
''');
    expect((await Process.run('/bin/chmod', ['700', tool.path])).exitCode, 0);
  }

  Future<void> tick(IphoneInstall app, int n) async {
    for (int i = 0; i < n; i++) {
      now = now.add(const Duration(minutes: 15));
      for (final p in pulses.toList()) {
        p.once();
      }
      final guard = Stopwatch()..start();
      while (app.busy) {
        if (guard.elapsed.inSeconds > 9) fail('timed out');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
  }

  Future<void> run(String kind) async {
    await init();
    IphoneInstall open() =>
        IphoneInstall(Directory('${base.path}/state'), this, clock: () => now)
          ..start();
    await runZoned(
      () async {
        var m = open();
        try {
          await m.run(enableAfter: true);
          expect(m.expires, DateTime.utc(2026, 12, 25, 9, 30));
          await tick(m, 383);
          expect(calls, 1);
          if (kind == 'offline') {
            await offline();
          } else {
            response = kind;
          }
          await tick(m, 1);
          expect(calls, 2);
          expect(m.expires, DateTime.utc(2026, 12, 25, 9, 30));
          if (kind == 'offline') {
            expect(outcome.readAsStringSync(), 'ConnectionRefusedError');
            await restore();
          }
          response = 'success';
          if (kind == 'gateway') {
            expect(outcome.readAsStringSync(), 'HTTP502');
          }
          final shouldRecover = kind == 'offline' || kind == 'gateway';
          expect(m.paused, !shouldRecover);
          await tick(m, 1);
          expect(calls, shouldRecover ? 3 : 2);
          print(
            '15 min after restore / attempts=$calls paused=${m.paused} expiry=${m.expires}',
          );
          await tick(m, 95);
          m.dispose();
          m = open();
          await tick(m, 193);
          final good = m.expires!.isAfter(now);
          print(
            'app restart and past original 7-day expiry / valid=$good attempts=$calls paused=${m.paused} now=$now',
          );
          expect(good, shouldRecover);
          expect(calls, shouldRecover ? 3 : 2);
          if (shouldRecover)
            expect(m.expires, DateTime.utc(2026, 12, 29, 9, 45));
        } finally {
          m.dispose();
          await offline();
        }
      },
      zoneSpecification: ZoneSpecification(
        createPeriodicTimer: (self, parent, zone, duration, cb) {
          if (duration != const Duration(minutes: 15))
            return parent.createPeriodicTimer(zone, duration, cb);
          final t = Pulse((timer) => zone.runUnary(cb, timer));
          pulses.add(t);
          return t;
        },
      ),
    );
    expect(pulses.any((p) => p.isActive), false);
  }
}

void main() {
  test('签名进程无响应时强制结束并返回可显示的错误', () async {
    final child = await Process.start('/bin/sh', [
      '-c',
      "trap '' TERM; echo ready; exec sleep 30",
    ]);
    final ready = child.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    await ready;
    await expectLater(
      waitForSigner(
        child,
        child.stderr.drain<void>(),
        const Duration(milliseconds: 20),
      ),
      throwsA(isA<InstallIssue>()),
    );
    expect(await child.exitCode.timeout(const Duration(seconds: 1)), isNot(0));
  }, skip: Platform.isWindows);

  for (final kind in ['offline', 'gateway', 'auth', 'unchanged']) {
    test('自动续签只在明确的临时连接失败后补签，重启后保留结果 / $kind', () async {
      final tmp = Directory.systemTemp.createTempSync('swipe-file-loopback-');
      final s = Sim(tmp);
      try {
        await s.run(kind);
      } finally {
        await s.offline();
        tmp.deleteSync(recursive: true);
      }
    }, skip: Platform.isWindows || !File('/usr/bin/python3').existsSync());
  }
}
