import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'iphone_device.dart';
import 'iphone_install.dart';

/// Returns stdout only on success. Neither stream is logged or forwarded.
typedef CoreDeviceProcess =
    Future<String> Function(
      String executable,
      List<String> arguments,
      Duration timeout,
      Map<String, String> environment,
    );

typedef _Phone = ({PhoneTarget target, String id});
typedef _Bundle = ({String id, String version, String build});

Future<String> _runTool(
  String executable,
  List<String> arguments,
  Duration timeout,
  Map<String, String> environment,
) async {
  final child = await Process.start(
    executable,
    arguments,
    environment: environment,
  );
  final bytes = BytesBuilder(copy: false);
  try {
    final (status, _, _, _) = await (
      child.exitCode,
      child.stdin.close(),
      child.stderr.drain<void>(),
      child.stdout.forEach((chunk) {
        if (bytes.length + chunk.length > 8 * 1024 * 1024) {
          child.kill(ProcessSignal.sigkill);
          throw const FormatException();
        }
        bytes.add(chunk);
      }),
    ).wait.timeout(timeout);
    if (status != 0) throw ProcessException(executable, const [], '', status);
    return utf8.decode(bytes.takeBytes());
  } on TimeoutException {
    child.kill(ProcessSignal.sigkill);
    rethrow;
  }
}

// xcrun may prompt for developer tools when Xcode is missing. Only launch
// with an explicit full Xcode directory containing devicectl.
String? _developerDirectory() {
  if (!Platform.isMacOS) return null;
  final preset = Platform.environment['DEVELOPER_DIR'];
  for (final root in [
    if (preset != null && preset.isNotEmpty) preset,
    '/Applications/Xcode.app',
    '/Applications/Xcode-beta.app',
  ]) {
    if (!p.isAbsolute(root)) continue;
    final path = p.normalize(root);
    final dir = path.endsWith('.app')
        ? p.join(path, 'Contents', 'Developer')
        : path;
    if (dir.endsWith('.app/Contents/Developer') &&
        File(p.join(dir, 'usr', 'bin', 'devicectl')).existsSync())
      return dir;
  }
  return null;
}

/// Mac-only fallback for a previously recorded phone. Never pairs, unlocks,
/// signs, launches or removes an application.
class CoreDeviceBridge {
  final CoreDeviceProcess _run;
  final String? Function() _developer;
  final Duration _verificationDelay;

  CoreDeviceBridge({
    CoreDeviceProcess run = _runTool,
    String? Function() developerDirectory = _developerDirectory,
    Duration verificationDelay = const Duration(seconds: 1),
  }) : _run = run,
       _developer = developerDirectory,
       _verificationDelay = verificationDelay;

  static final _serial = RegExp(
    r'^(?:[a-fA-F0-9]{8}-[a-fA-F0-9]{16}|[a-fA-F0-9]{40})$',
  );
  static final _uuid = RegExp(
    r'^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$',
  );
  static const _unavailable = InstallIssue(
    '暂时连不上原 iPhone，请解锁并保持同一局域网连接，或改用数据线。',
    retry: true,
  );
  static const _uncertain = InstallIssue(
    '未能确认原 iPhone 上的安装结果，自动续签已暂停。请检查手机后手动重试。',
  );
  static const _invalid = InstallIssue('无线设备服务返回的信息与原手机不符，请连接数据线核对。');

  Future<Map> _ctl(List<String> args, {int seconds = 15}) async {
    try {
      final dir = _developer();
      if (dir == null) throw _unavailable;
      final output = await _run(
        '/usr/bin/xcrun',
        ['devicectl', ...args, '--timeout', '$seconds', '-j', '-', '--quiet'],
        Duration(seconds: seconds + 5),
        {'DEVELOPER_DIR': dir},
      );
      final json = jsonDecode(output) as Map;
      final outcome = json['info']?['outcome'];
      if (json['error'] != null || (outcome != null && outcome != 'success')) {
        throw const FormatException();
      }
      final result = json['result'] as Map;
      final device = result['deviceIdentifier'];
      final flag = args.indexOf('--device');
      if (flag >= 0 &&
          device != null &&
          (device is! String ||
              device.toLowerCase() != args[flag + 1].toLowerCase())) {
        throw const FormatException();
      }
      return result;
    } on InstallIssue {
      rethrow;
    } on ProcessException {
      throw _unavailable;
    } on TimeoutException {
      throw _unavailable;
    } catch (_) {
      throw _invalid;
    }
  }

  Future<_Phone?> _lookup(String key, {String? expectedID}) async {
    final result = await _ctl(['list', 'devices'], seconds: 8);
    final devices = result['devices'];
    if (devices is! List) throw _invalid;
    _Phone? found;
    for (final row in devices.whereType<Map>()) {
      final hardware = row['hardwareProperties'];
      final connection = row['connectionProperties'];
      final id = row['identifier'];
      final expected = expectedID != null && id == expectedID;
      final serial = hardware is Map ? hardware['udid'] : null;
      if (serial is! String || !_serial.hasMatch(serial)) {
        if (expected) throw _invalid;
        continue;
      }
      final phone = PhoneTarget(serial, usb: false, coreDevice: true);
      if (phone.key != key) {
        if (expected) throw _invalid;
        continue;
      }
      if (hardware is! Map ||
          connection is! Map ||
          hardware['deviceType'] != 'iPhone' ||
          connection['pairingState'] != 'paired' ||
          connection['transportType'] != 'localNetwork') {
        if (expectedID != null) throw _invalid;
        continue;
      }
      // --device also accepts ambiguous names. Pass only CoreDevice UUIDs.
      if (id is! String || !_uuid.hasMatch(id) || found != null) throw _invalid;
      found = (target: phone, id: id);
    }
    return found;
  }

  Future<PhoneTarget?> findPaired(String expectedKey) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedKey)) return null;
    try {
      return (await _lookup(expectedKey))?.target;
    } catch (_) {
      return null;
    }
  }

  Future<String> _ready(PhoneTarget target, {String? expectedID}) async {
    if (target.usb || !target.coreDevice || !_serial.hasMatch(target.serial)) {
      throw const InstallIssue('无线续签只适用于已配对的原 iPhone。');
    }
    final device = await _lookup(target.key, expectedID: expectedID);
    if (device == null) throw _unavailable;
    if (expectedID != null && device.id != expectedID) throw _invalid;
    // Querying lockState can reconnect a dormant CoreDevice tunnel.
    final lock = await _ctl([
      'device',
      'info',
      'lockState',
      '--device',
      device.id,
    ]);
    if (lock['passcodeRequired'] is! bool) throw _invalid;
    if (lock['passcodeRequired'] == true) {
      throw const InstallIssue('请解锁原 iPhone，并保持无线连接。', retry: true);
    }
    return device.id;
  }

  Future<void> preflight(PhoneTarget target) async {
    try {
      await _ready(target);
    } on InstallIssue {
      rethrow;
    } catch (_) {
      throw _unavailable;
    }
  }

  Future<String> _local(String tool, List<String> args) =>
      _run('/usr/bin/$tool', args, const Duration(seconds: 45), const {});

  Future<_Bundle> _bundle(String path) async {
    final output = await _local('plutil', [
      '-convert',
      'json',
      '-o',
      '-',
      p.join(path, 'Info.plist'),
    ]);
    final info = jsonDecode(output) as Map;
    final bundle = (
      id: info['CFBundleIdentifier'] as String,
      version: info['CFBundleShortVersionString'] as String,
      build: info['CFBundleVersion'] as String,
    );
    if (bundle.version.isEmpty || bundle.build.isEmpty)
      throw const FormatException();
    return bundle;
  }

  XmlElement _field(XmlElement dict, String key) {
    final elements = dict.childElements.toList();
    for (var i = 0; i + 1 < elements.length; i += 2) {
      if (elements[i].localName == 'key' && elements[i].innerText == key) {
        return elements[i + 1];
      }
    }
    throw const FormatException();
  }

  Future<String> _verify(String path, String id, PhoneTarget target) async {
    XmlElement plist(String body) =>
        XmlDocument.parse(body).rootElement.findElements('dict').single;
    final profile = plist(
      await _local('security', [
        'cms',
        '-D',
        '-i',
        p.join(path, 'embedded.mobileprovision'),
      ]),
    );
    final team = _field(
      profile,
      'TeamIdentifier',
    ).findElements('string').single.innerText;
    if (!RegExp(r'^[A-Z0-9]{10}$').hasMatch(team) ||
        !_field(profile, 'ProvisionedDevices')
            .findElements('string')
            .any(
              (e) => e.innerText.toLowerCase() == target.serial.toLowerCase(),
            ))
      throw const FormatException();
    await _local('codesign', ['--verify', path]);
    final signed = plist(
      await _local('codesign', ['-d', '--entitlements', ':-', path]),
    );
    for (final entitlements in [_field(profile, 'Entitlements'), signed]) {
      if (_field(entitlements, 'application-identifier').innerText !=
          '$team.$id') {
        throw const FormatException();
      }
    }
    return team;
  }

  String? _appPath(Object? value) {
    final url = value is String ? Uri.tryParse(value) : null;
    if (url == null ||
        url.scheme != 'file' ||
        url.host.isNotEmpty ||
        !url.path.startsWith('/'))
      return null;
    final path = p.posix.normalize(url.path);
    if (!path.endsWith('.app')) return null;
    // iOS may spell the same app path /var/... or /private/var/...
    return path.replaceFirst(RegExp(r'^/private/var/'), '/var/');
  }

  Future<String> _installedPath(
    String device,
    _Bundle bundle, {
    bool requireSameVersion = true,
  }) async {
    final result = await _ctl([
      'device',
      'info',
      'apps',
      '--device',
      device,
      '--bundle-id',
      bundle.id,
    ]);
    final apps = result['apps'];
    if (apps is List && apps.length == 1) {
      final app = apps.single as Map;
      final path = _appPath(app['url']);
      final versionMatches =
          !requireSameVersion ||
          (app['version'] == bundle.version &&
              app['bundleVersion'].toString() == bundle.build);
      if (app['bundleIdentifier'] == bundle.id &&
          versionMatches &&
          app['builtByDeveloper'] == true &&
          app['containerAccessible'] == true &&
          path != null) {
        return path;
      }
    }
    throw const InstallIssue('未能核对原 iPhone 上灵感库的版本和访问权限，请连接数据线手动检查。');
  }

  // A successful receipt can precede the updated apps listing. Only repeat
  // read-only checks, always using the device UUID pinned before installation.
  Future<void> _confirm(
    PhoneTarget target,
    String device,
    _Bundle bundle,
    String before,
    Object? receiptUrl,
  ) async {
    final expectedPath = _appPath(receiptUrl);
    if (receiptUrl != null &&
        (expectedPath == null || expectedPath == before)) {
      throw _uncertain;
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) await Future<void>.delayed(_verificationDelay);
      try {
        await _ready(target, expectedID: device);
        final path = await _installedPath(device, bundle);
        if (path == before) continue;
        if (expectedPath != null && path != expectedPath) throw _uncertain;
        return;
      } on InstallIssue catch (error) {
        if (!error.retry) rethrow;
      }
    }
    throw _uncertain;
  }

  /// The signer has checked the IPA digest, archive paths, symlinks, target
  /// and expiration dates. Extract into a new private directory for ditto.
  Future<void> installSigned(
    PhoneTarget target,
    File signedIpa,
    Directory scratch,
  ) async {
    Directory? unpacked;
    var submitted = false;
    try {
      final device = await _ready(target);
      unpacked = await scratch.absolute.createTemp('coredevice-');
      await _local('ditto', [
        '-x',
        '-k',
        signedIpa.absolute.path,
        unpacked.path,
      ]);
      final app = p.join(unpacked.path, 'Payload', 'Runner.app');
      final widget = p.join(app, 'PlugIns', 'InspirationControl.appex');
      final bundle = await _bundle(app);
      final extension = await _bundle(widget);
      const base = 'com.inspirationinbox.inspirationNext';
      final team = await _verify(app, bundle.id, target);
      if ((bundle.id != base && bundle.id != '$base.$team') ||
          extension !=
              (
                id: '${bundle.id}.Control',
                version: bundle.version,
                build: bundle.build,
              ) ||
          await _verify(widget, extension.id, target) != team) {
        throw const FormatException();
      }

      final before = await _installedPath(
        device,
        bundle,
        requireSameVersion: !target.packageUpgrade,
      );
      await _ready(target, expectedID: device);
      // A timeout from this point may hide a completed installation.
      submitted = true;
      final result = await _ctl([
        'device',
        'install',
        'app',
        '--device',
        device,
        app,
      ], seconds: 145);
      final installed = (result['installedApplications'] as List).single as Map;
      if ((installed['bundleIdentifier'] ?? installed['bundleID']) !=
          bundle.id) {
        throw _uncertain;
      }
      await _confirm(
        target,
        device,
        bundle,
        before,
        installed['installationURL'],
      );
    } catch (error) {
      if (submitted) throw _uncertain;
      if (error is InstallIssue) rethrow;
      throw const InstallIssue('未能核对 iPhone 安装包和扩展的签名，已停止无线续签。');
    } finally {
      if (unpacked != null) await unpacked.delete(recursive: true);
    }
  }
}
