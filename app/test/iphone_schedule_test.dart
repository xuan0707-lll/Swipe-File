import 'dart:io';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_install.dart';
import 'package:inspiration_next/iphone_device.dart';
import 'iphone_install_test.dart' as fixture;

final t0 = DateTime.utc(2026, 12, 19, 9, 30);

class Mirror implements PersonalSigning {
  final DateTime Function() clock;
  Mirror(this.clock);
  @override
  String get packageKey => '9' * 64;
  List<PhoneTarget> phones = [fixture.one];
  final calls = <DateTime>[];
  final auto = <bool>[];
  int scans = 0;
  DateTime? forced;
  InstallIssue? problem;
  @override
  Future<List<PhoneTarget>> discover() async {
    scans++;
    return phones;
  }

  @override
  Future<void> forget() async {}
  @override
  Future<DateTime> install(
    PhoneTarget dest, {
    required bool automatic,
    required void Function(String) report,
  }) async {
    expect(dest.key, fixture.one.key);
    calls.add(clock());
    auto.add(automatic);
    if (problem != null) throw problem!;
    return forced ?? clock().add(const Duration(days: 7));
  }
}

void simulate(
  void Function(FakeAsync, IphoneInstall Function(), Mirror) scenario,
) {
  final tmp = Directory.systemTemp.createTempSync('inspiration-fake-device-');
  try {
    fakeAsync((zone) {
      DateTime now() => t0.add(zone.elapsed);
      final service = Mirror(now);
      IphoneInstall create() => IphoneInstall(tmp, service, clock: now);
      scenario(zone, create, service);
      zone.flushMicrotasks();
      expect(zone.periodicTimerCount, 0);
    });
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

void main() {
  test('14 full days: real periodic timer, no manual check', () {
    simulate((zone, create, s) {
      final app = create()..start();
      app.run(enableAfter: true);
      zone.flushMicrotasks();
      expect(app.expires, DateTime.utc(2026, 12, 26, 9, 30));
      zone.elapse(const Duration(days: 3, hours: 23, minutes: 59));
      expect(s.scans, 1);
      zone.elapse(const Duration(minutes: 1));
      expect(app.expires, DateTime.utc(2026, 12, 30, 9, 30));
      zone.elapse(const Duration(days: 3));
      expect(app.expires, DateTime.utc(2026, 12, 30, 9, 30));
      zone.elapse(const Duration(days: 7));
      expect(s.calls, [
        t0,
        DateTime.utc(2026, 12, 23, 9, 30),
        DateTime.utc(2026, 12, 27, 9, 30),
        DateTime.utc(2026, 12, 31, 9, 30),
      ]);
      expect(s.auto, [false, true, true, true]);
      expect(app.expires, DateTime.utc(2027, 1, 7, 9, 30));
      print('14d / actions=${s.calls} auto=${s.auto} until=${app.expires}');
      app.dispose();
      final reloaded = create()..start();
      zone.flushMicrotasks();
      expect(reloaded.expires, DateTime.utc(2027, 1, 7, 9, 30));
      expect(reloaded.automatic, true);
      expect(s.calls.length, 4);
      reloaded.dispose();
    });
  });
  test(
    'USB disconnected, then wrong device only, original returns over Wi-Fi 15min before expiry',
    () {
      simulate((zone, create, s) {
        final app = create();
        app.run(enableAfter: true);
        zone.flushMicrotasks();
        s.phones = [];
        zone.elapse(const Duration(days: 5));
        expect(app.attention, true);
        expect(app.paused, false);
        s.phones = [fixture.other];
        zone.elapse(const Duration(days: 1, hours: 23, minutes: 30));
        expect(s.calls.length, 1);
        s.phones = [fixture.other, fixture.wifi];
        zone.elapse(const Duration(minutes: 14, seconds: 59));
        expect(s.calls.length, 1);
        zone.elapse(const Duration(seconds: 1));
        expect(s.calls.last, DateTime.utc(2026, 12, 26, 9, 15));
        expect(app.expires, DateTime.utc(2027, 1, 2, 9, 15));
        expect(app.attention, false);
        print('recovery / actions=${s.calls} until=${app.expires}');
        app.dispose();
      });
    },
  );
  test(
    'desktop closed 8 days, no signing until restart, retry with matching device',
    () {
      simulate((zone, create, s) {
        final app = create();
        app.run(enableAfter: true);
        zone.flushMicrotasks();
        app.dispose();
        zone.elapse(const Duration(days: 8));
        expect(s.calls.length, 1);
        final newApp = create()..start();
        zone.flushMicrotasks();
        expect(s.calls, [t0, DateTime.utc(2026, 12, 27, 9, 30)]);
        expect(newApp.expires, DateTime.utc(2027, 1, 3, 9, 30));
        print('restart / actions=${s.calls} until=${newApp.expires}');
        newApp.dispose();
      });
    },
  );
  test(
    'token failure or expired profile cannot move the date or silently retry',
    () {
      for (final expiredToken in [true, false]) {
        simulate((zone, create, s) {
          var app = create();
          app.run(enableAfter: true);
          zone.flushMicrotasks();
          if (expiredToken) {
            s.problem = const InstallIssue('登录已失效');
          } else {
            s.forced = DateTime.utc(2026, 12, 26, 9, 30);
          }
          zone.elapse(const Duration(days: 5));
          expect(app.paused, true);
          expect(app.expires, DateTime.utc(2026, 12, 26, 9, 30));
          expect(app.status, contains(expiredToken ? '登录已失效' : '没有延长'));
          print('failed / ${app.status} last confirmed=${app.expires}');
          app.dispose();
          app = create()..start();
          zone.elapse(const Duration(days: 3));
          expect(s.calls.length, 2);
          expect(app.paused, true);
          app.dispose();
        });
      }
    },
  );
  test('automatic switched off: no new discovery across two weeks', () {
    simulate((zone, create, s) {
      final app = create();
      app.run(enableAfter: true);
      zone.flushMicrotasks();
      zone.elapse(const Duration(days: 3));
      app.setAutomatic(false);
      app.dispose();
      final reloaded = create()..start();
      zone.elapse(const Duration(days: 14));
      expect(s.scans, 1);
      expect(s.calls, [t0]);
      reloaded.dispose();
    });
  });
}
