import 'dart:typed_data';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_device.dart';
import 'package:inspiration_next/iphone_install.dart';

import 'iphone_install_test.dart' as fixture;

class Fallback implements PersonalSigning, PairedPhoneDiscovery {
  List<PhoneTarget> visible = [fixture.one];
  PhoneTarget? wireless = const PhoneTarget(
    '00000001-0000000000001234',
    usb: false,
    coreDevice: true,
  );
  bool serviceDown = false;
  int searches = 0;
  final installs = <PhoneTarget>[];
  @override
  String get packageKey => '1' * 64;
  @override
  Future<void> forget() async {}
  @override
  Future<List<PhoneTarget>> discover() async {
    if (serviceDown) throw const InstallIssue('unavailable', retry: true);
    return visible;
  }

  @override
  Future<PhoneTarget?> findPaired(String expectedKey) async {
    expect(expectedKey, fixture.one.key);
    searches++;
    return wireless;
  }

  @override
  Future<DateTime> install(
    PhoneTarget target, {
    required bool automatic,
    required void Function(String) report,
  }) async {
    installs.add(target);
    return fixture.start.add(Duration(days: installs.length * 7));
  }
}

void main() {
  late Directory dir;
  late Fallback service;
  late DateTime clock;
  late IphoneInstall model;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('swipe-failover-');
    service = Fallback();
    clock = fixture.start;
    model = IphoneInstall(dir, service, clock: () => clock);
  });
  tearDown(() {
    model.dispose();
    dir.deleteSync(recursive: true);
  });
  test('首次必须用线，已有有线或常规无线通道时不启动备用通道', () async {
    service.visible = [];
    await model.run(enableAfter: true);
    expect(service.searches, 0);
    expect(service.installs, isEmpty);
    service.visible = [fixture.one];
    await model.run(enableAfter: true);
    service.visible = [fixture.wifi];
    clock = clock.add(const Duration(days: 5));
    await model.check();
    expect(service.searches, 0);
    expect(service.installs.length, 2);
  });
  for (final down in [false, true]) {
    test('仅原机可走备用通道，断线后自动恢复且只提交一次 / serviceDown=$down', () async {
      await model.run(enableAfter: true);
      service.visible = [fixture.other];
      service.serviceDown = down;
      final original = service.wireless;
      service.wireless = fixture.other;
      clock = clock.add(const Duration(days: 4));
      await model.check();
      expect(model.paused, false);
      expect(service.installs.length, 1);
      expect(model.expires, fixture.start.add(const Duration(days: 7)));
      service.wireless = original;
      clock = clock.add(const Duration(minutes: 15));
      await Future.wait([model.check(), model.check()]);
      expect(service.searches, 2);
      expect(service.installs.length, 2);
      expect(service.installs.last.coreDevice, true);
      expect(
        service.installs.last.previousExpiry,
        fixture.start.add(const Duration(days: 7)),
      );
      expect(model.expires, fixture.start.add(const Duration(days: 14)));
    });
  }
  test('安装前拒绝异常压缩路径和符号链接', () {
    for (final path in [
      '../test',
      'Payload/Runner.app/../../test',
      '/tmp/test',
      r'Payload\..\test',
      'Payload/alias',
    ]) {
      final a = ZipDecoder().decodeBytes(fixture.receipt());
      final file = ArchiveFile(path, 1, [65]);
      if (path == 'Payload/alias') {
        file.mode = 0xa1ff;
        file.isSymbolicLink = true;
      }
      a.addFile(file);
      final bytes = ZipEncoder().encode(a)!;
      expect(
        () => installedExpiry(Uint8List.fromList(bytes), fixture.one.serial),
        throwsA(anything),
        reason: path,
      );
    }
  });
}
