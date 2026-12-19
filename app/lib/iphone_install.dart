import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'iphone_device.dart';

class InstallIssue implements Exception {
  final String message;
  final bool retry;
  const InstallIssue(this.message, {this.retry = false});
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
      if (_package != signing.packageKey) {
        paused = true;
        status = '电脑端的 iPhone 包有变化，请核对后手动更新。';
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
  bool get due =>
      installed &&
      !clock().toUtc().isBefore(expires!.subtract(const Duration(days: 3)));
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

  Future<void> run({bool background = false, bool enableAfter = false}) async {
    if (_closed || busy || !available) return;
    if (background &&
        (!automatic || paused || !due || _package != signing.packageKey))
      return;
    busy = true;
    void report(String text) {
      status = text;
      _notify();
    }

    report('正在查找 iPhone…');
    try {
      final phones = await signing.discover();
      final match = phones
          .where((d) => _key == null ? d.usb : d.key == _key)
          .toList();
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
      final until = (await signing.install(
        device,
        automatic: background,
        report: report,
      )).toUtc();
      if (!until.isAfter(clock().toUtc()) ||
          (expires != null && !until.isAfter(expires!))) {
        throw const InstallIssue('签名有效期没有延长，未确认续签。请检查手机和 Apple 账户后重试。');
      }
      final first = !installed;
      _key = device.key;
      suffix = device.suffix;
      expires = until;
      _package = signing.packageKey;
      if (first) automatic = enableAfter;
      paused = false;
      _save();
      status = first ? '安装服务已完成，请在手机上打开灵感库，再扫码配对。' : '已续签，新的到期时间已核对。';
    } on InstallIssue catch (error) {
      paused = installed && (!error.retry || _package != signing.packageKey);
      status = automatic && !paused && error.retry
          ? '${error.message}将在 15 分钟后重试。'
          : error.message;
    } catch (_) {
      paused = installed;
      status = '未能确认安装结果，请检查手机状态和磁盘空间后重试。';
    } finally {
      if (installed) {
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
      paused = automatic = false;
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
