import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_core_device.dart';
import 'package:inspiration_next/iphone_device.dart';
import 'package:inspiration_next/iphone_install.dart';
import 'package:path/path.dart' as p;

const phone = PhoneTarget(
  '00000001-000000000000ABCD',
  usb: false,
  coreDevice: true,
);
const other = '00000002-000000000000ABCD';
const uuid = '00000000-1122-3344-5566-778899AABBCC';
const alternate = '00000000-1122-3344-5566-AABBCCDDEEFF';
const developerDir = '/Applications/Fixture Xcode.app/Contents/Developer';
const team = 'AAAAAAAAAA';
const bundle = 'com.inspirationinbox.inspirationNext.$team';

Map row({
  String? serial,
  String id = uuid,
  String type = 'iPhone',
  String transport = 'localNetwork',
  String state = 'paired',
}) => {
  'identifier': id,
  'hardwareProperties': {'udid': serial ?? phone.serial, 'deviceType': type},
  'connectionProperties': {
    'pairingState': state,
    'transportType': transport,
    'tunnelState': 'disconnected',
  },
};

String reply(Map result) => jsonEncode({
  'info': {'outcome': 'success'},
  'result': result,
});

Matcher issue(bool retry) => throwsA(
  isA<InstallIssue>()
      .having((e) => e.retry, 'retry', retry)
      .having((e) => e.message, 'message', isNot(contains(phone.serial))),
);

// All subprocesses, including the Apple device service and signing tools, are
// simulated. The only files created by these tests are empty scratch folders.
class Fixture {
  final commands = <List<String>>[];
  late final CoreDeviceBridge bridge = CoreDeviceBridge(
    run: run,
    developerDirectory: () => developerDir,
    verificationDelay: Duration.zero,
  );
  List<Map> devices = [row(serial: other, id: alternate), row()];
  List<Map>? afterDevices;
  final before = <String, dynamic>{};
  final after = <String, dynamic>{};
  var queries = 0, installs = 0, locks = 0;
  int? lockOn, failScan;
  var scans = 0, staleReads = 0;
  var afterDevice = uuid;
  var receipt = bundle, profileSerial = phone.serial;
  var receiptDevice = uuid, receiptKey = 'bundleIdentifier';
  String? receiptUrl;
  var extensionBuild = '34', extensionEntitlement = '$team.$bundle.Control';
  bool rejectSignature = false, loseReceipt = false;

  Future<String> run(
    String executable,
    List<String> args,
    Duration timeout,
    Map<String, String> environment,
  ) async {
    commands.add([executable, ...args]);
    if (executable == '/usr/bin/xcrun') {
      if (environment['DEVELOPER_DIR'] != developerDir ||
          args.first != 'devicectl' ||
          args.skip(args.length - 3).join(' ') != '-j - --quiet') {
        throw StateError('Unexpected devicectl invocation');
      }
      if (args[1] == 'list') {
        if (++scans == failScan)
          throw ProcessException(executable, args, phone.serial);
        return reply({
          'devices': installs == 0 ? devices : afterDevices ?? devices,
        });
      }
      if (args[4] != '--device' || args[5] != uuid)
        throw StateError('Wrong target');
      if (args[2] == 'install' && args[3] == 'app') {
        installs++;
        if (loseReceipt) return 'corrupt ${phone.serial}';
        return reply({
          'deviceIdentifier': receiptDevice,
          'installedApplications': [
            {receiptKey: receipt, 'installationURL': receiptUrl},
          ],
        });
      }
      if (args[3] == 'lockState')
        return reply({'passcodeRequired': ++locks == lockOn});
      if (args[3] == 'apps' && args[6] == '--bundle-id' && args[7] == bundle) {
        queries++;
        return reply({
          'deviceIdentifier': installs == 0 ? uuid : afterDevice,
          'apps': [
            {
              'bundleIdentifier': bundle,
              'version': '1.2.3',
              'bundleVersion': '34',
              'builtByDeveloper': true,
              'containerAccessible': true,
              'url':
                  'file:///private/var/containers/Bundle/Application/${installs == 0 || queries <= 1 + staleReads ? "old" : "new"}/Runner.app/',
              ...installs == 0 ? before : after,
            },
          ],
        });
      }
      throw StateError('Unexpected device access');
    }
    final widget = args.last.contains('InspirationControl.appex');
    final id = widget ? '$bundle.Control' : bundle;
    String entitlements(String value) =>
        '<dict><key>application-identifier</key><string>$value</string></dict>';
    switch (executable) {
      case '/usr/bin/ditto':
        return '';
      case '/usr/bin/plutil':
        return jsonEncode({
          'CFBundleIdentifier': id,
          'CFBundleShortVersionString': '1.2.3',
          'CFBundleVersion': widget ? extensionBuild : '34',
        });
      case '/usr/bin/security':
        return '<plist><dict><key>TeamIdentifier</key><array><string>$team</string></array>'
            '<key>ProvisionedDevices</key><array><string>${profileSerial.toLowerCase()}</string></array>'
            '<key>Entitlements</key>${entitlements("$team.$id")}</dict></plist>';
      case '/usr/bin/codesign':
        if (args.first == '--verify') {
          if (widget && rejectSignature)
            throw ProcessException(executable, args, phone.serial);
          return '';
        }
        return '<plist>${entitlements(widget ? extensionEntitlement : "$team.$id")}</plist>';
      default:
        throw StateError('Unexpected process');
    }
  }
}

void main() {
  late Fixture fake;
  late Directory scratch;
  late File ipa;
  Future<void> install() => fake.bridge.installSigned(phone, ipa, scratch);

  setUp(() {
    fake = Fixture();
    scratch = Directory.systemTemp.createTempSync('swipe core device ');
    ipa = File(p.join(scratch.path, 'signed file.ipa'));
  });
  tearDown(() {
    final files = scratch.listSync();
    scratch.deleteSync(recursive: true);
    expect(files, isEmpty);
  });

  test(
    'unavailable Xcode or invalid receipt never launches developer tools',
    () async {
      final missing = CoreDeviceBridge(
        run: fake.run,
        developerDirectory: () => null,
      );
      expect(await missing.findPaired(phone.key), isNull);
      await expectLater(missing.preflight(phone), issue(true));
      expect(await fake.bridge.findPaired(''), isNull);
      expect(fake.commands, isEmpty);
    },
  );

  test(
    'only a unique, paired wireless iPhone with the exact receipt hash qualifies',
    () async {
      final found = await fake.bridge.findPaired(phone.key);
      expect(found?.serial, phone.serial);
      expect(found?.usb, isFalse);
      expect(found?.coreDevice, isTrue);
      for (final entries in [
        [row(serial: other)],
        [row(state: 'unpaired')],
        [row(transport: 'wired')],
        [row(type: 'iPad')],
        [row(), row(id: alternate)],
        [row(id: 'phone name')],
      ]) {
        fake.devices = entries;
        expect(await fake.bridge.findPaired(phone.key), isNull);
      }
    },
  );

  test(
    'preflight reopens a dormant tunnel and rejects a locked or disconnected phone',
    () async {
      await fake.bridge.preflight(phone);
      fake.lockOn = 2;
      await expectLater(fake.bridge.preflight(phone), issue(true));
      fake.devices = [row(serial: other)];
      await expectLater(fake.bridge.preflight(phone), issue(true));
      expect(fake.locks, 2);
      expect(fake.queries, 0);
    },
  );

  test(
    'same build on original device, fresh bundle path, no unfiltered app query',
    () async {
      await install();
      expect(fake.installs, 1);
      expect(fake.queries, 2);
      final ditto = fake.commands.singleWhere(
        (c) => c.first == '/usr/bin/ditto',
      );
      expect(ditto.sublist(1, 4), ['-x', '-k', ipa.absolute.path]);
      expect(p.isWithin(scratch.absolute.path, ditto.last), isTrue);
      final installArgs = fake.commands.singleWhere(
        (c) => c.contains('install'),
      );
      expect(installArgs.sublist(1, 8), [
        'devicectl',
        'device',
        'install',
        'app',
        '--device',
        uuid,
        p.join(ditto.last, 'Payload', 'Runner.app'),
      ]);
      expect(fake.commands.where((c) => c.contains('--verify')).length, 2);
      expect(fake.commands.where((c) => c.contains('apps')).length, 2);
      expect(fake.commands.any((c) => c.contains('uninstall')), isFalse);
    },
  );

  test(
    'signature, extension build, entitlement or UDID mismatch stops before device app access',
    () async {
      for (final invalid in [
        Fixture()..rejectSignature = true,
        Fixture()..extensionBuild = '33',
        Fixture()..extensionEntitlement = '$team.other',
        Fixture()..profileSerial = other,
      ]) {
        fake = invalid;
        await expectLater(install(), issue(false));
        expect(fake.queries, 0);
        expect(fake.installs, 0);
      }
    },
  );

  test(
    'the existing application must match every field and be accessible',
    () async {
      for (final change in [
        {'version': '1.2.4'},
        {'bundleVersion': '35'},
        {'bundleIdentifier': '$bundle.other'},
        {'builtByDeveloper': false},
        {'containerAccessible': false},
        {'url': ''},
      ]) {
        fake = Fixture()..before.addAll(change);
        await expectLater(install(), issue(false));
        expect(fake.queries, 1);
        expect(fake.installs, 0);
      }
    },
  );

  test(
    'locked or missing phone immediately before installation is retryable',
    () async {
      for (final offline in [Fixture()..lockOn = 2, Fixture()..failScan = 2]) {
        fake = offline;
        await expectLater(install(), issue(true));
        expect(fake.installs, 0);
      }
    },
  );

  test(
    'older receipts with a matching bundle ID and equivalent iOS path work',
    () async {
      fake.receiptKey = 'bundleID';
      fake.receiptUrl =
          'file:///var/containers/Bundle/Application/new/Runner.app';
      await install();
      expect(fake.installs, 1);
      expect(fake.queries, 2);
    },
  );

  test(
    'a delayed listing or a temporary disconnection retries only reads on the same phone',
    () async {
      for (final scenario in [
        Fixture()..staleReads = 2,
        Fixture()..failScan = 3,
        Fixture()..lockOn = 3,
      ]) {
        fake = scenario;
        fake.receiptUrl =
            'file:///var/containers/Bundle/Application/new/Runner.app';
        await install();
        expect(fake.installs, 1);
        expect(fake.scans, fake.staleReads > 0 ? 5 : 4);
        final post = fake.commands
            .skipWhile((c) => !c.contains('install'))
            .skip(1);
        for (final cmd in post) {
          expect(cmd.first, '/usr/bin/xcrun');
          if (cmd[2] == 'list') {
            expect(cmd[3], 'devices');
          } else {
            expect(cmd.sublist(2, 4), ['device', 'info']);
            expect(cmd.sublist(5, 7), ['--device', uuid]);
            expect(cmd[4], anyOf('lockState', 'apps'));
          }
        }
      }
    },
  );

  test(
    'three stale readbacks exhaust the limit without another install',
    () async {
      fake.staleReads = 3;
      await expectLater(install(), issue(false));
      expect(fake.installs, 1);
      expect(fake.queries, 4); // One pre-install query plus three readbacks.
      expect(fake.scans, 5);
    },
  );

  test('ambiguous receipts stop before any follow-up device command', () async {
    for (final ambiguous in [
      Fixture()..loseReceipt = true,
      Fixture()..receipt = '$bundle.other',
      Fixture()..receiptDevice = alternate,
      Fixture()
        ..receiptUrl =
            'file:///var/containers/Bundle/Application/old/Runner.app/',
    ]) {
      fake = ambiguous;
      await expectLater(install(), issue(false));
      expect(fake.installs, 1);
      expect(fake.commands.last, contains('install'));
    }
  });

  test(
    'a conflicting phone identity or app record halts verification immediately',
    () async {
      for (final ambiguous in [
        Fixture()..afterDevices = [row(id: alternate)],
        Fixture()..afterDevices = [row(serial: other)],
        Fixture()..afterDevices = [row(), row(id: alternate)],
        Fixture()..afterDevices = [row(state: 'unpaired')],
        Fixture()..afterDevice = alternate,
        Fixture()
          ..receiptUrl =
              'file:///var/containers/Bundle/Application/unexpected/Runner.app/',
        Fixture()..after['bundleIdentifier'] = '$bundle.other',
        Fixture()..after['containerAccessible'] = false,
        Fixture()..after['bundleVersion'] = '35',
      ]) {
        fake = ambiguous;
        await expectLater(install(), issue(false));
        expect(fake.installs, 1);
        expect(fake.scans, 3);
        expect(
          fake.commands.where(
            (c) => c.contains('--device') && !c.contains(uuid),
          ),
          isEmpty,
        );
      }
    },
  );

  test(
    'wireless package upgrade accepts older installed version before install and requires new version after',
    () async {
      const upgradingPhone = PhoneTarget(
        '00000001-000000000000ABCD',
        usb: false,
        coreDevice: true,
        packageUpgrade: true,
      );
      fake = Fixture()
        ..before['version'] = '0.4.12'
        ..before['bundleVersion'] = '21';
      await fake.bridge.installSigned(upgradingPhone, ipa, scratch);
      expect(fake.installs, 1);

      // Post-install still reporting the old version must halt verification.
      fake = Fixture()
        ..before['version'] = '0.4.12'
        ..before['bundleVersion'] = '21'
        ..after['version'] = '0.4.12'
        ..after['bundleVersion'] = '21';
      await expectLater(
        fake.bridge.installSigned(upgradingPhone, ipa, scratch),
        issue(false),
      );
      expect(fake.installs, 1);
    },
  );
}
