import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'iphone_device.dart';

class InstallIssue implements Exception {
  final String message;
  final bool retry;
  final bool canRevalidate;
  const InstallIssue(
    this.message, {
    this.retry = false,
    this.canRevalidate = false,
  });
}

/// The secondary transport can only look up a previously enrolled phone.
abstract interface class PairedPhoneDiscovery {
  Future<PhoneTarget?> findPaired(String expectedKey);
}

/// Reauthentication must always be initiated by the user in the app.
abstract interface class AccountRevalidation {
  Future<void> verifyOriginalAccount();
}

abstract interface class PersonalSigning {
  String get packageKey;
  Future<List<PhoneTarget>> discover();
  Future<DateTime> install(
    PhoneTarget target, {
    required bool automatic,
    required void Function(String) report,
  });
  Future<void> forget();
}

/// The preference and receipt live outside the synchronised library. A timer
/// never starts sign-in, switches phones or downloads a new app version.
class IphoneInstall extends ChangeNotifier {
  final Directory directory;
  final PersonalSigning signing;
  final DateTime Function() clock;
  Timer? _timer;
  bool _closed = false;
  bool busy = false, automatic = false, paused = false;
  String status = '';
  bool _offerVerification = false;
  bool get canRevalidate =>
      installed && signing is AccountRevalidation && _offerVerification;
  String? _key, suffix, _package;
  DateTime? expires;
  File get _receipt => File(p.join(directory.path, 'receipt.json'));

  IphoneInstall(this.directory, this.signing, {this.clock = DateTime.now}) {
    try {
      if (!_receipt.existsSync()) return;
      final json = jsonDecode(_receipt.readAsStringSync()) as Map;
      if (json['schema'] != 1 ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(json['device']) ||
          !RegExp(r'^[a-fA-F0-9]{4}$').hasMatch(json['suffix']))
        throw const FormatException();
      _key = json['device'];
      suffix = json['suffix'];
      _package = json['package'];
      expires = DateTime.parse(json['expires']).toUtc();
      paused = json['paused'] == true;
      automatic = json['enabled'] == true;
      if (paused) status = '上次未能确认续签，请连接原手机，手动重试。';
      _offerVerification = json['verify'] == true;
      if (_offerVerification && paused)
        status = '请用首次安装的 Apple 账户重新验证，无需清除登录记录。';
      if (_package != signing.packageKey && !paused && automatic) {
        status = '检测到电脑端有新版 iPhone 安装包，将在连接原手机后自动更新。';
      } else if (_package != signing.packageKey && !paused) {
        status = '检测到电脑端有新版 iPhone 安装包，可点击“手动续签”更新。';
      }
    } catch (_) {
      paused = true;
      automatic = false;
      status = '上次安装记录读取失败，已停止自动续签。';
    }
  }

  bool get available => RegExp(r'^[0-9a-f]{64}$').hasMatch(signing.packageKey);
  bool get installed => expires != null;
  bool get hasComponent =>
      Directory(p.join(directory.path, 'component')).existsSync();
  bool get packageChanged => installed && _package != signing.packageKey;
  bool get due =>
      installed &&
      (packageChanged ||
          !clock().toUtc().isBefore(expires!.subtract(const Duration(days: 3))));
  bool get attention => automatic && (paused || due);

  void _notify() {
    if (!_closed) notifyListeners();
  }

  void start() {
    if (_closed || !automatic || paused || !available || _timer != null) return;
    _timer = Timer.periodic(
      const Duration(minutes: 15),
      (_) => unawaited(check()),
    );
    unawaited(check());
  }

  Future<void> check() async {
    if (_closed || busy || !automatic || paused || !due || !available) return;
    await run(background: true);
  }

  void _save() {
    directory.createSync(recursive: true);
    final tmp = File('${_receipt.path}.new');
    tmp.writeAsStringSync(
      jsonEncode({
        'schema': 1,
        'enabled': automatic,
        'paused': paused,
        if (_offerVerification) 'verify': true,
        'device': _key,
        'suffix': suffix,
        'package': _package,
        'expires': expires!.toUtc().toIso8601String(),
      }),
      flush: true,
    );
    tmp.renameSync(_receipt.path);
  }

  void setAutomatic(bool value) {
    if (_closed || busy || !installed) return;
    final previous = automatic;
    try {
      automatic = value;
      _save();
      _timer?.cancel();
      _timer = null;
      if (value) start();
    } catch (_) {
      automatic = previous;
      status = '未能保存设置，请检查磁盘空间和权限。';
    }
    _notify();
  }

  Future<List<PhoneTarget>> _matchingPhones() async {
    final saved = _key;
    final service = signing;
    final canRecover =
        saved != null && expires != null && service is PairedPhoneDiscovery;
    try {
      final phones = await service.discover();
      final found = phones
          .where((d) => saved == null ? d.usb && !d.coreDevice : d.key == saved)
          .map(
            (d) => saved != null && packageChanged
                ? PhoneTarget(
                    d.serial,
                    usb: d.usb,
                    coreDevice: d.coreDevice,
                    previousExpiry: d.previousExpiry ?? expires,
                    packageUpgrade: true,
                  )
                : d,
          )
          .toList();
      if (found.isNotEmpty || !canRecover) return found;
    } on InstallIssue catch (error) {
      if (!error.retry || !canRecover) rethrow;
    }
    if (_closed || service is! PairedPhoneDiscovery) return [];
    final device = await (service as PairedPhoneDiscovery).findPaired(saved);
    if (device == null ||
        device.key != saved ||
        !device.coreDevice ||
        device.usb)
      return [];
    return [
      PhoneTarget(
        device.serial,
        usb: false,
        coreDevice: true,
        previousExpiry: expires,
        packageUpgrade: packageChanged,
      ),
    ];
  }

  Future<void> run({bool background = false, bool enableAfter = false}) async {
    if (_closed || busy || !available) return;
    if (background && (!automatic || paused || !due)) return;
    busy = true;
    void report(String text) {
      status = text;
      _notify();
    }

    report('正在查找 iPhone…');
    try {
      final match = await _matchingPhones();
      if (match.length != 1) {
        throw InstallIssue(
          _key != null
              ? '未找到尾号 $suffix 的原手机，请用数据线连接并解锁。'
              : match.isEmpty
              ? '请用数据线连接 iPhone，解锁并点“信任”。'
              : '请只保留一台用数据线连接的 iPhone。',
          retry: true,
        );
      }
      final device = match.single;
      if (_closed) return;
      // Mark the attempt before invoking the service. A crash must not
      // start an uncontrolled retry loop on next launch.
      if (installed) {
        paused = true;
        _save();
      }
      final upgrading = packageChanged;
      final until = (await signing.install(
        device,
        automatic: background,
        report: report,
      )).toUtc();
      if (_closed) return;
      if (!until.isAfter(clock().toUtc()) ||
          (!upgrading && expires != null && !until.isAfter(expires!))) {
        throw const InstallIssue('签名有效期没有延长，未确认续签。请检查手机和 Apple 账户后重试。');
      }
      _offerVerification = false;
      final first = !installed;
      _key = device.key;
      suffix = device.suffix;
      expires = until;
      _package = signing.packageKey;
      if (first) automatic = enableAfter;
      paused = false;
      _save();
      status = first
          ? '安装服务已完成，请在手机上打开灵感库，再扫码配对。'
          : upgrading
          ? 'iPhone 已同步更新到新版。'
          : '已续签，新的到期时间已核对。';
    } on InstallIssue catch (error) {
      _offerVerification = error.canRevalidate && (!background || !error.retry);
      paused = installed && !error.retry;
      status = automatic && !paused && error.retry
          ? '${error.message}将在 15 分钟后重试。'
          : error.message;
    } catch (_) {
      paused = installed;
      status = '未能确认安装结果，请检查手机状态和磁盘空间后重试。';
    } finally {
      if (!_closed && installed) {
        try {
          _save();
        } catch (_) {
          paused = true;
          status = '无法保存续签记录，自动续签已暂停。请检查磁盘。';
        }
      }
      busy = false;
      if (_closed || paused || !automatic) {
        _timer?.cancel();
        _timer = null;
      } else if (_timer == null && installed) {
        _timer = Timer.periodic(
          const Duration(minutes: 15),
          (_) => unawaited(check()),
        );
      }
      _notify();
    }
  }

  Future<void> verifyAndRenew() async {
    if (_closed || busy || !canRevalidate) return;
    busy = true;
    status = '请在独立窗口里验证原 Apple 账户。';
    _notify();
    try {
      await (signing as AccountRevalidation).verifyOriginalAccount();
      _offerVerification = false;
    } on InstallIssue catch (error) {
      status = error.message;
      return;
    } catch (_) {
      status = '未能完成验证，请稍后重试。';
      return;
    } finally {
      busy = false;
      _notify();
    }
    await run();
  }

  Future<void> forget() async {
    if (_closed || busy) return;
    if (installed) setAutomatic(false);
    busy = true;
    _notify();
    try {
      await signing.forget();
      if (await _receipt.exists()) await _receipt.delete();
      _package = _key = suffix = null;
      expires = null;
      _offerVerification = paused = automatic = false;
      status = '已清除本机签名材料与登录记录。手机和文案库均保留。';
    } catch (_) {
      status = '清理未完成，请退出验证窗口后重试。';
    } finally {
      busy = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    super.dispose();
  }
}
