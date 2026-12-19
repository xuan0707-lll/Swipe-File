import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_device.dart';
import 'package:inspiration_next/iphone_signing.dart';
import 'package:path/path.dart' as p;

import 'iphone_core_device_test.dart' as fixture;

// A real subprocess stands in for the sign-only helper. All Apple commands
// go through the in-memory bridge fixture, with no account or network access.
const _helper = r'''#!/bin/sh
set -eu
printf 'sign\n' >> calls
[ "$#" -eq 6 ] && [ "$1" = sign ] && [ "$2" = --apple-id ] &&
  [ "$3" = --package ] && [ "$5" = --output ] || exit 91
[ -f "$4" ] || exit 92
case "$6" in
  */signed-*/phone.ipa) ;;
  *) exit 93 ;;
esac
/bin/cat diagnostic >&2
if [ -f refused ]; then exit 1; fi
/bin/cp signed-fixture.ipa "$6"
''';

final _previous = DateTime.utc(2090, 1, 2);
final _renewed = _previous.add(const Duration(days: 4));

List<int> _profiles({bool wrongPhone = false, bool stale = false}) {
  final archive = Archive();
  for (final widget in [false, true]) {
    final prefix = widget ? 'PlugIns/InspirationControl.appex/' : '';
    final id = '${fixture.team}.${fixture.bundle}${widget ? ".Control" : ""}';
    final serial = widget && wrongPhone ? fixture.other : fixture.phone.serial;
    final expiry = widget
        ? (stale ? _previous : _renewed)
        : _renewed.add(const Duration(minutes: 1));
    final data = utf8.encode(
      'stub<plist version="1.0"><dict>'
      '<key>ExpirationDate</key><date>${expiry.toIso8601String()}</date>'
      '<key>ProvisionedDevices</key><array><string>$serial</string></array>'
      '<key>TeamIdentifier</key><array><string>${fixture.team}</string></array>'
      '<key>Entitlements</key><dict><key>application-identifier</key>'
      '<string>$id</string></dict></dict></plist>stub',
    );
    archive.addFile(
      ArchiveFile(
        'Payload/Runner.app/${prefix}embedded.mobileprovision',
        data.length,
        data,
      ),
    );
  }
  return ZipEncoder().encode(archive)!;
}

void main() {
  group('sign-only helper and paired wireless install', () {
    late Directory root;
    late File helper, package, signed, diagnostic;
    late fixture.Fixture device;
    File file(String name) => File(p.join(root.path, name));
    String digest(File f) => sha256.convert(f.readAsBytesSync()).toString();
    int calls() =>
        file('calls').existsSync() ? file('calls').readAsLinesSync().length : 0;
    Future<DateTime> run() =>
        SidelightSigning(root, bridge: device.bridge).runVerified(
          PhoneTarget(
            fixture.phone.serial,
            usb: false,
            coreDevice: true,
            previousExpiry: _previous,
          ),
          helper,
          digest(helper),
          package,
          digest(package),
        );

    setUp(() async {
      root = Directory.systemTemp.createTempSync('wireless signer fixture ');
      helper = file('test signer')..writeAsStringSync(_helper);
      expect(
        (await Process.run('/bin/chmod', ['700', helper.path])).exitCode,
        0,
      );
      package = file('unsigned fixture.ipa')
        ..writeAsStringSync('unsigned stub');
      signed = file('signed-fixture.ipa')..writeAsBytesSync(_profiles());
      diagnostic = file('diagnostic')..writeAsStringSync('signing completed\n');
      device = fixture.Fixture();
    });
    tearDown(() {
      final leftovers = root.listSync().whereType<Directory>().toList();
      root.deleteSync(recursive: true);
      expect(leftovers, isEmpty);
    });

    test(
      'milliseconds resembling HTTP codes do not block a successful signature',
      () async {
        diagnostic.writeAsStringSync(
          '21:00:02.401 INFO signing completed\n'
          '21:00:02.403 INFO writing output\n'
          '21:00:02.429 INFO done\n',
        );
        device.staleReads = 2;
        expect(await run(), _renewed);
        expect(calls(), 1);
        expect(device.installs, 1);
        expect(device.queries, 4);
        final extraction = device.commands.singleWhere(
          (c) => c.first == '/usr/bin/ditto',
        );
        expect(p.basename(extraction[3]), 'phone.ipa');
        expect(p.isWithin(root.path, extraction[3]), isTrue);
      },
    );

    for (final code in [401, 403, 429]) {
      test(
        'an explicit HTTP $code takes precedence over a transport error',
        () async {
          diagnostic.writeAsStringSync('connection timed out\nHTTP $code\n');
          file('refused').createSync();
          await expectLater(run(), fixture.issue(false));
          expect(calls(), 1);
          expect(device.installs, 0);
        },
      );
    }

    test('locked phone prevents starting the signer', () async {
      device.lockOn = 1;
      await expectLater(run(), fixture.issue(true));
      expect(calls(), 0);
      expect(device.installs, 0);
    });

    for (final stale in [true, false]) {
      test(
        'an extension with ${stale ? "unchanged expiry" : "another UDID"} blocks extraction',
        () async {
          signed.writeAsBytesSync(_profiles(wrongPhone: !stale, stale: stale));
          await expectLater(run(), fixture.issue(false));
          expect(calls(), 1);
          expect(
            device.commands.where((c) => c.first == '/usr/bin/ditto'),
            isEmpty,
          );
          expect(device.installs, 0);
        },
      );
    }

    test(
      'a lost installation receipt cannot re-enter signing or installation',
      () async {
        device.loseReceipt = true;
        await expectLater(run(), fixture.issue(false));
        expect(calls(), 1);
        expect(device.installs, 1);
        expect(device.commands.last, contains('install'));
      },
    );
  }, skip: Platform.isWindows);
}
