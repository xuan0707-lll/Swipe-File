import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_install.dart';
import 'package:inspiration_next/iphone_service_route.dart';
import 'package:path/path.dart' as p;

const primary = 'mac-ani.jkcoxson.com';
const backup = 'ani.stikstore.app';
const identity = {
  'client_info':
      '<MacBookPro17,1> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>',
  'user_agent': 'akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0',
};
const mac = 'MacBookPro17-1-Mac-OS-X-27-2-1-26B131';
const provisioned = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>keychain_identifier</key><data>AAAAAAAAAAAAAAAAAAAAAA==</data>
<key>adi_pb</key><data>
  AQIDBA==
</data>
</dict></plist>''';

Matcher issue(bool retry) =>
    throwsA(isA<InstallIssue>().having((e) => e.retry, 'retry', retry));

void main() {
  late Directory base, home;
  late File config, lock, original;
  late List<Uri> probes;
  late int calls;

  setUp(() {
    base = Directory.systemTemp.createTempSync('service-route-');
    home = Directory(p.join(base.path, 'Sidelight'))..createSync();
    config = File(p.join(home.path, 'sign-in-routes.json'));
    lock = File('${home.path}.signing.lock');
    original = File(p.join(home.path, 'state.plist'))
      ..writeAsStringSync(provisioned);
    probes = [];
    calls = 0;
  });

  tearDown(() => base.deleteSync(recursive: true));

  File state([String host = backup]) =>
      File(p.join(home.path, 'anisette', host, mac, 'state.plist'));

  String nativeRoute([String host = backup]) =>
      const JsonEncoder.withIndent('  ').convert({
        'active': {'server': 'https://$host', 'identity': identity},
        'servers': [
          'https://$primary',
          'https://ani.sidestore.zip',
          'https://$backup',
          'https://ani.npeg.us',
          'https://ani.iloader.app',
        ],
        'identities': [identity],
      });

  void prepare([String host = backup]) {
    state(host)
      ..createSync(recursive: true)
      ..writeAsStringSync(provisioned);
    config.writeAsStringSync(nativeRoute(host));
  }

  SigningServiceRoute route([int status = 200]) => SigningServiceRoute(
    probe: (uri) async {
      probes.add(uri);
      return status;
    },
  );

  Future<int> sign() async => ++calls;

  test(
    'missing config only probes the native default, even with other states',
    () async {
      state()
        ..createSync(recursive: true)
        ..writeAsStringSync(provisioned);
      await expectLater(
        route(502).withAvailableService(home, sign),
        issue(true),
      );
      expect(calls, 0);
      expect(config.existsSync(), isFalse);
      expect(
        await route().withAvailableService(home, () async {
          expect(config.existsSync(), isFalse);
          return sign();
        }),
        1,
      );
      expect(
        probes,
        List.filled(2, Uri.parse('https://$primary/v3/client_info')),
      );
      expect(config.existsSync(), isFalse);
      expect(original.readAsStringSync(), provisioned);
    },
  );

  test('uses only the route saved by a successful native sign-in', () async {
    for (final host in [
      backup,
      'ani.sidestore.zip',
      'ani.npeg.us',
      'ani.iloader.app',
    ]) {
      prepare(host);
      await expectLater(
        route(502).withAvailableService(home, sign),
        issue(true),
      );
      expect(config.readAsStringSync(), nativeRoute(host));
      await route().withAvailableService(home, () async {
        expect(config.readAsStringSync(), nativeRoute(host));
        return sign();
      });
      expect(probes, List.filled(2, Uri.parse('https://$host/v3/client_info')));
      expect(config.readAsStringSync(), nativeRoute(host));
      expect(state(host).readAsStringSync(), provisioned);
      probes.clear();
    }
    expect(calls, 4);
  });

  test('explicit native primary uses root state', () async {
    config.writeAsStringSync(nativeRoute(primary));
    expect(await route().withAvailableService(home, sign), 1);
    expect(probes.single.host, primary);
    expect(config.readAsStringSync(), nativeRoute(primary));
  });

  test('rate limit, timeout and server errors wait without signing', () async {
    prepare();
    for (final status in [302, 408, 425, 429, 500, 502, 503, 504]) {
      await expectLater(
        route(status).withAvailableService(home, sign),
        issue(true),
      );
    }
    for (final error in [
      TimeoutException('timeout'),
      const SocketException('offline'),
      const FormatException(),
    ]) {
      final check = SigningServiceRoute(probe: (_) async => throw error);
      await expectLater(check.withAvailableService(home, sign), issue(true));
    }
    expect(probes.map((uri) => uri.host), everyElement(backup));
    expect(calls, 0);
    expect(config.readAsStringSync(), nativeRoute());
  });

  test('explicit refusal never starts the signer', () async {
    for (final status in [401, 403]) {
      await expectLater(
        route(status).withAvailableService(home, sign),
        issue(false),
      );
    }
    expect(probes.map((uri) => uri.host), everyElement(primary));
    expect(calls, 0);
  });

  test(
    'invalid config, unlisted servers or different identities fail closed',
    () async {
      prepare();
      final valid = nativeRoute();
      for (final input in [
        '{}',
        'not JSON',
        'x' * 17000,
        valid.replaceFirst('https:', 'http:'),
        valid.replaceFirst(backup, 'example.com'),
        valid.replaceFirst(primary, 'example.com'),
        valid.replaceFirst(backup, '$backup/path'),
        valid.replaceFirst(backup, 'name@$backup'),
        valid.replaceFirst('akd/1.0 CFNetwork', 'unknown'),
        valid.replaceFirst('"active":', '"active":null,"active":'),
        valid.replaceFirst('"active":', '"extra":true,"active":'),
        valid.replaceAll('MacBookPro17,1', 'MacBookPro18,1'),
      ]) {
        config.writeAsStringSync(input);
        await expectLater(
          route().withAvailableService(home, sign),
          issue(false),
        );
        expect(config.readAsStringSync(), input);
      }
      expect(probes, isEmpty);
      expect(calls, 0);
    },
  );

  test(
    'never lets the signer provision a missing or malformed state',
    () async {
      original.deleteSync();
      await expectLater(route().withAvailableService(home, sign), issue(false));
      prepare();
      for (final data in [
        'bad XML',
        provisioned.replaceFirst('AQIDBA==', ''),
        provisioned.replaceFirst('AAAAAAAAAAAAAAAAAAAAAA==', 'AQ=='),
      ]) {
        state().writeAsStringSync(data);
        await expectLater(
          route().withAvailableService(home, sign),
          issue(false),
        );
      }
      expect(probes, isEmpty);
      expect(calls, 0);
    },
  );

  test('detects both route and machine changes during probe', () async {
    prepare();
    final changed = SigningServiceRoute(
      probe: (_) async {
        config.writeAsStringSync(nativeRoute(primary));
        return 200;
      },
    );
    await expectLater(changed.withAvailableService(home, sign), issue(false));
    expect(config.readAsStringSync(), nativeRoute(primary));
    final swapped = SigningServiceRoute(
      probe: (_) async {
        original.writeAsStringSync(
          provisioned.replaceFirst('AQIDBA==', 'AQIDBQ=='),
        );
        return 200;
      },
    );
    await expectLater(swapped.withAvailableService(home, sign), issue(false));
    expect(calls, 0);
  });

  test(
    'action error propagates once, lock releases, route stays untouched',
    () async {
      prepare();
      const failure = InstallIssue('failure');
      await expectLater(
        route().withAvailableService(home, () async {
          calls++;
          throw failure;
        }),
        throwsA(same(failure)),
      );
      expect(calls, 1);
      expect(config.readAsStringSync(), nativeRoute());
      expect(await route().withAvailableService(home, sign), 2);
    },
  );

  test('concurrent call cannot start a second signature', () async {
    prepare();
    final started = Completer<void>();
    final release = Completer<void>();
    final first = route().withAvailableService(home, () async {
      started.complete();
      await release.future;
      return sign();
    });
    await started.future;
    try {
      await expectLater(route().withAvailableService(home, sign), issue(true));
      expect(config.existsSync(), isTrue);
    } finally {
      release.complete();
    }
    expect(await first, 1);
    expect(config.readAsStringSync(), nativeRoute());
  });

  test(
    'rejects symlinks in config, lock, and home without following them',
    () async {
      final target = File(p.join(base.path, 'target'))
        ..writeAsStringSync('original');
      for (final file in [config, lock]) {
        if (file.existsSync()) file.deleteSync();
        final link = Link(file.path)..createSync(target.path);
        await expectLater(
          route().withAvailableService(home, sign),
          issue(false),
        );
        expect(target.readAsStringSync(), 'original');
        link.deleteSync();
      }
      final alias = Link(p.join(base.path, 'alias'))..createSync(home.path);
      await expectLater(
        route().withAvailableService(Directory(alias.path), sign),
        issue(false),
      );
      expect(probes, isEmpty);
      expect(calls, 0);
    },
    skip: Platform.isWindows,
  );

  test(
    'linked state cannot trigger a new identity or contact a server',
    () async {
      prepare();
      state().deleteSync();
      Link(state().path).createSync(original.path);
      await expectLater(route().withAvailableService(home, sign), issue(false));
      expect(probes, isEmpty);
      expect(calls, 0);
      expect(config.readAsStringSync(), nativeRoute());
    },
    skip: Platform.isWindows,
  );

  test(
    'an OS lock guards other processes and releases on process death',
    () async {
      final child = await Process.start('/usr/bin/python3', [
        '-I',
        '-B',
        '-c',
        '''
import fcntl, sys
with open(sys.argv[1], 'a') as handle:
    fcntl.lockf(handle, fcntl.LOCK_EX)
    print('ready', flush=True)
    sys.stdin.read()
''',
        lock.path,
      ], workingDirectory: base.path);
      try {
        final ready = await child.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 10));
        expect(ready, 'ready');
        await expectLater(
          route().withAvailableService(home, sign),
          issue(true),
        );
        expect(probes, isEmpty);
        expect(calls, 0);
      } finally {
        child.kill(ProcessSignal.sigkill);
        await child.exitCode;
        await child.stdin.close();
      }
      expect(lock.existsSync(), isTrue);
      expect(await route().withAvailableService(home, sign), 1);
    },
    skip: Platform.isWindows || !File('/usr/bin/python3').existsSync(),
  );
}
