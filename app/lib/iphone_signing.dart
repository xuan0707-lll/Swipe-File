import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:path/path.dart' as p;

import 'iphone_core_device.dart';
import 'iphone_device.dart';
import 'iphone_service_route.dart';
import 'iphone_install.dart';

// Keep the subprocess and its pipes outside the isolate closure.
Future<DateTime> _readResult(String path, String serial) =>
    Isolate.run(() => installedExpiry(File(path).readAsBytesSync(), serial));

// Only the bundled vault-enabled helper is allowed. Never download a CLI
// that writes Apple accounts or developer private keys as plain files.
class SidelightSigning
    implements PersonalSigning, PairedPhoneDiscovery, AccountRevalidation {
  static const _url = String.fromEnvironment('IPHONE_IPA_URL');
  final Directory directory;
  final CoreDeviceBridge bridge;
  final SigningServiceRoute routes;
  SidelightSigning(
    this.directory, {
    CoreDeviceBridge? bridge,
    SigningServiceRoute? routes,
  }) : bridge = bridge ?? CoreDeviceBridge(),
       routes = routes ?? SigningServiceRoute();

  @override
  Future<PhoneTarget?> findPaired(String expectedKey) =>
      bridge.findPaired(expectedKey);

  @override
  String get packageKey => const String.fromEnvironment('IPHONE_IPA_SHA256');
  bool get _win => Platform.isWindows;
  String get _digest => const String.fromEnvironment('IPHONE_SIGNER_SHA256');
  File get _tool {
    final bin = File(Platform.resolvedExecutable).parent;
    return File(
      _win
          ? p.join(bin.path, 'SwipeFileSigner.exe')
          : p.join(bin.parent.path, 'Helpers', 'SwipeFileSigner'),
    );
  }

  Directory get _home => Directory(p.join(directory.path, 'Sidelight'));
  File get _account => File(p.join(_home.path, 'accounts.vault'));

  Future<void> checkStorage() async {
    if (!await _home.exists()) return;
    if (await FileSystemEntity.type(_home.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const InstallIssue('签名资料目录无效，已停止操作。');
    }
    await for (final f in _home.list(recursive: true, followLinks: false)) {
      if ([
        'accounts.json',
        'key.pem',
      ].contains(p.basename(f.path).toLowerCase())) {
        throw const InstallIssue('发现旧版未加密的登录资料。请先清除本机登录记录，再用原账户验证。');
      }
    }
    if (await _account.exists()) {
      final header = [...ascii.encode('SWIPE-VAULT'), 1];
      if (await FileSystemEntity.type(_account.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await _account.length() <= header.length ||
          !listEquals(
            await _account.openRead(0, header.length).expand((b) => b).toList(),
            header,
          )) {
        throw const InstallIssue('登录资料格式无效，已停止操作。');
      }
    }
  }

  File get _ipa {
    final bin = File(Platform.resolvedExecutable).parent;
    final local = File(
      p.join(
        _win ? bin.path : p.join(bin.parent.path, 'Resources'),
        'Inspiration-iPhone.ipa',
      ),
    );
    return local.existsSync()
        ? local
        : File(p.join(directory.path, '$packageKey.ipa'));
  }

  @override
  Future<List<PhoneTarget>> discover() async {
    try {
      return await connectedPhones();
    } catch (_) {
      throw InstallIssue(
        _win
            ? '无法连接 Apple 设备服务。请检查 Windows 的“Apple 设备”，再用数据线连接。'
            : '无法连接 iPhone，请在访达中确认信任并重新连接。',
        retry: true,
      );
    }
  }

  static Future<bool> matches(File file, String expected) async =>
      await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file &&
      (await sha256.bind(file.openRead()).first).toString() == expected;

  Future<void> _prepare(
    File file,
    String expected,
    String url,
    bool automatic,
  ) async {
    if (await matches(file, expected)) return;
    if (automatic ||
        url.isEmpty ||
        !p.equals(file.parent.path, directory.path)) {
      throw const InstallIssue('安装文件缺失或校验失败。请通过完整的电脑预览版手动重试。');
    }
    final uri = Uri.parse(url);
    if (uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        uri.userInfo.isNotEmpty ||
        !uri.path.contains('/releases/download/'))
      throw const InstallIssue('未配置可信的下载地址。');
    final tmp = await directory.createTemp('download-');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      var next = uri;
      for (var i = 0; i < 4; i++) {
        final request = await client.getUrl(next);
        request.followRedirects = false;
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.isRedirect) {
          next = next.resolve(
            response.headers.value(HttpHeaders.locationHeader)!,
          );
          if (next.scheme != 'https' ||
              next.userInfo.isNotEmpty ||
              !{
                'github.com',
                'release-assets.githubusercontent.com',
                'objects.githubusercontent.com',
              }.contains(next.host))
            break;
          continue;
        }
        if (response.statusCode != 200) break;
        final partial = File(p.join(tmp.path, 'file'));
        var size = 0;
        final sink = partial.openWrite();
        try {
          await for (final part in response.timeout(
            const Duration(seconds: 25),
          )) {
            size += part.length;
            if (size > 80 * 1024 * 1024) throw const FormatException();
            sink.add(part);
          }
        } finally {
          await sink.close();
        }
        if (!await matches(partial, expected))
          throw const InstallIssue('下载文件校验失败，已停止安装。');
        await partial.rename(file.path);
        return;
      }
      throw const InstallIssue('GitHub 下载未完成，请检查网络并重试。');
    } on InstallIssue {
      rethrow;
    } catch (_) {
      throw const InstallIssue('下载未完成，请检查网络和磁盘空间后重试。');
    } finally {
      client.close(force: true);
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }

  // Sidelight owns the secure fields, 2FA and the encrypted session.
  // The desktop only receives a bounded result code, never prompt text.
  @override
  Future<void> verifyOriginalAccount() => routes.withLoginLock(
    _home,
    () => loginWithWindow(_tool, _digest, revalidate: true),
  );

  Future<void> loginWithWindow(
    File tool,
    String digest, {
    bool revalidate = false,
  }) async {
    await checkStorage();
    if ((await _account.exists()) != revalidate ||
        !await matches(tool, digest)) {
      throw const InstallIssue('验证组件或账户发生变化，已停止。请重新检查安装包。');
    }
    final priorVault = revalidate
        ? await sha256.bind(_account.openRead()).first
        : null;
    final Process child;
    try {
      child = await Process.start(
        tool.path,
        [revalidate ? '--swipe-revalidate' : '--swipe-login'],
        workingDirectory: directory.path,
        environment: {_win ? 'APPDATA' : 'XDG_CONFIG_HOME': directory.path},
      );
    } on ProcessException {
      throw const InstallIssue('无法打开 Sidelight 验证窗口，请检查电脑安装包。');
    }
    final drained = Future.wait([
      child.stdout.drain<void>(),
      child.stderr.drain<void>(),
    ]);
    await child.stdin.close();
    final code = await waitForSigner(
      child,
      drained,
      const Duration(minutes: 8),
    );
    if (code != 0) {
      throw InstallIssue(switch (code) {
        2 => '已取消验证，没有开始安装。',
        10 => 'Apple 未接受账户或密码。请先核对登录信息，避免反复尝试。',
        11 => 'Apple 账户已锁定。请先在 Apple 官方渠道恢复账户。',
        12 => '暂时无法连接验证服务，请检查网络后再试。',
        13 => '验证码未通过或已过期，请稍后重新验证。',
        14 => '无法加密保存签名资料，请检查系统账户和存储权限。',
        17 => '请使用第一次安装时的 Apple 账户和个人团队。已保留原登录记录。',
        15 => 'Apple 要求额外验证，请先在受信任的设备上检查账户。',
        -1 => '验证超时，已停止安装。',
        _ => '未完成 Apple 账户验证，安装已停止。',
      });
    }
    await checkStorage();
    if (!await _account.exists()) {
      throw const InstallIssue('未确认登录资料保存成功，安装已停止。');
    }
    if (priorVault != null &&
        await sha256.bind(_account.openRead()).first == priorVault) {
      throw const InstallIssue('未确认账户重新验证成功，已保留原登录记录。');
    }
  }

  Future<void> _chmod(String path) async {
    if ((await Process.run('/bin/chmod', ['700', path])).exitCode != 0) {
      throw const InstallIssue('无法保护本机签名目录，操作已停止。');
    }
  }

  @override
  Future<DateTime> install(
    PhoneTarget target, {
    required bool automatic,
    required void Function(String) report,
  }) async {
    await directory.create(recursive: true);
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const InstallIssue('安装目录无效。');
    }
    if (!_win) await _chmod(directory.path);
    await checkStorage();
    final ipa = _ipa;
    report('正在核对 iPhone 安装包和签名组件…');
    await _prepare(ipa, packageKey, _url, automatic);
    if (_digest.isEmpty || !await matches(_tool, _digest)) {
      throw const InstallIssue('安全签名组件缺失或校验失败，未启动登录。');
    }
    if (!await _account.exists()) {
      if (automatic) throw const InstallIssue('登录已失效，请手动验证。');
      report('请在 Sidelight 验证窗口中登录。完成后会自动继续安装。');
      await _home.create();
      await routes.withLoginLock(_home, () => loginWithWindow(_tool, _digest));
      await checkStorage();
    }
    report('正在为尾号 ${target.suffix} 的设备签名并安装…');
    return runVerified(target, _tool, _digest, ipa, packageKey);
  }

  Future<DateTime> runVerified(
    PhoneTarget target,
    File tool,
    String toolDigest,
    File ipa,
    String ipaDigest,
  ) async {
    if (target.coreDevice) {
      if (target.previousExpiry == null || target.usb) {
        throw const InstallIssue('首次安装时，请用数据线连接 iPhone。');
      }
      await bridge.preflight(target);
    }
    Future<DateTime> signOnce() =>
        _submit(target, tool, toolDigest, ipa, ipaDigest);
    // Only a signed-in account uses the saved-session transport. The
    // independent login window has its own route negotiation.
    if (!await _account.exists()) return signOnce();
    await checkStorage();
    return routes.withAvailableService(_home, signOnce);
  }

  Future<DateTime> _submit(
    PhoneTarget target,
    File tool,
    String toolDigest,
    File ipa,
    String ipaDigest,
  ) async {
    if (!await matches(tool, toolDigest) || !await matches(ipa, ipaDigest)) {
      throw const InstallIssue('安装文件发生变化，请重试。');
    }
    final temp = await directory.createTemp('signed-');
    try {
      final output = File(p.join(temp.path, 'phone.ipa'));
      final child = await Process.start(
        tool.path,
        [
          'sign',
          '--apple-id',
          '--package',
          ipa.path,
          if (!target.coreDevice) ...[
            '--udid',
            target.serial,
            '--register-and-install',
          ],
          '--output',
          output.path,
        ],
        workingDirectory: directory.path,
        environment: {
          'RUST_LOG': 'info',
          if (_win)
            'APPDATA': directory.path
          else
            'XDG_CONFIG_HOME': directory.path,
        },
      );
      await child.stdin.close();
      // Never store or forward raw tool output or account identifiers.
      var installed = false;
      var expired = false;
      var missingAccount = false;
      var transient = false;
      var installing = false;
      var refused = false;
      var deviceGone = false;
      var certificateLimit = false;
      // Sidelight 1.1 reports failures on stderr. Only retry affirmative
      // transport errors before installation. A lost receipt is ambiguous.
      final connectionError = RegExp(
        r'connection ?refused|network is unreachable|network is down|no route to host|'
        r'connection reset by peer|connection timed out|connect timeout|'
        r'temporary failure in name resolution|failed to lookup address information|'
        // The bundled client decodes Anisette JSON before reporting HTTP
        // status. A 502 with a plain text body yields this specific error.
        r'anisette error: request error error (?:sending request for url|decoding response body)|'
        r'dns error|could not resolve host|nodename nor servname provided|'
        r'os error (?:50|51|54|60|61|101|110|111|10051|10054|10060|10061)\b',
        caseSensitive: false,
      );
      final permanentError = RegExp(
        r'account locked|too many requests|unauthorized|forbidden|'
        r'authentication failed|certificate has been revoked|'
        r'limit on certificates|(?:\bhttp(?:/\d+(?:\.\d+)?)?|\bstatus(?: code)?)'
        r'\s*[:=]?\s*(?:401|403|429)\b',
        caseSensitive: false,
      );
      Future<void> observe(Stream<List<int>> stream) async {
        await for (final line
            in stream
                .transform(const Utf8Decoder(allowMalformed: true))
                .transform(const LineSplitter())) {
          if (line.contains('Installing to device:')) installing = true;
          if (line.contains('Installation complete!')) installed = true;
          if (connectionError.hasMatch(line)) transient = true;
          if (permanentError.hasMatch(line)) refused = true;
          if (line.contains('Device ID ') && line.contains(' not found')) {
            deviceGone = true;
          }
          if (line.toLowerCase().contains('limit on certificates')) {
            certificateLimit = true;
          }
          if (line.contains('No account selected')) missingAccount = true;
          if (line.toLowerCase().contains('session has expired')) {
            expired = true;
          }
        }
      }

      final drain = Future.wait([observe(child.stdout), observe(child.stderr)]);
      final rc = await waitForSigner(child, drain, const Duration(minutes: 5));
      if (missingAccount) throw const InstallIssue('未找到已选的签名账户。请检查原电脑上的安装记录。');
      if (expired)
        throw const InstallIssue(
          '登录已失效，请用原 Apple 账户重新验证，无需清除登录记录。',
          canRevalidate: true,
        );
      if (rc > 0 && certificateLimit && !installing && !installed) {
        throw const InstallIssue('Apple 开发证书额度已满。为保护已安装的应用，本次没有撤销已有证书。');
      }
      if (rc > 0 &&
          (transient || deviceGone) &&
          !refused &&
          !installing &&
          !installed &&
          !await output.exists()) {
        if (deviceGone) {
          throw const InstallIssue('未连接到原 iPhone，请重新插线并解锁。', retry: true);
        }
        throw const InstallIssue('暂时连不上签名服务。', retry: true);
      }
      if (target.coreDevice &&
          rc == 0 &&
          !installing &&
          !installed &&
          !refused) {
        final DateTime expiry;
        try {
          if (await FileSystemEntity.type(output.path, followLinks: false) !=
                  FileSystemEntityType.file ||
              await output.length() > 128 * 1024 * 1024)
            throw const FormatException();
          expiry = await _readResult(output.path, target.serial);
        } catch (_) {
          throw const InstallIssue('无法核对手机和两个签名的有效期，已停止无线续签。');
        }
        if ((!target.packageUpgrade && !expiry.isAfter(target.previousExpiry!)) ||
            !expiry.isAfter(DateTime.now().toUtc())) {
          throw const InstallIssue('有效期没有延长，未安装。请检查 Apple 账户。');
        }
        await bridge.installSigned(target, output, temp);
        return expiry;
      }
      if (target.coreDevice ||
          rc != 0 ||
          !installed ||
          !await output.exists()) {
        throw const InstallIssue('未能确认安装。请检查手机信任、网络、个人团队和签名额度。多团队账户暂不支持自动选择。');
      }
      try {
        return await _readResult(output.path, target.serial);
      } catch (_) {
        throw const InstallIssue('安装服务已返回，但无法核对主程序和控制中心扩展的有效期。请查看手机，自动续签未启用。');
      }
    } finally {
      try {
        await temp.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<bool> _clearKeychain() async {
    final process = await Process.start(
      _tool.path,
      ['--swipe-forget'],
      environment: {'XDG_CONFIG_HOME': directory.path},
    );
    final pipes = Future.wait([
      process.stdout.drain<void>(),
      process.stderr.drain<void>(),
    ]);
    return await waitForSigner(process, pipes, const Duration(seconds: 45)) ==
        0;
  }

  @override
  Future<void> forget() async {
    if (!await directory.exists()) return;
    if (Platform.isMacOS &&
        await _home.exists() &&
        await _home
            .list(recursive: true, followLinks: false)
            .any((f) => f.path.endsWith('.vault'))) {
      if (_digest.isEmpty ||
          !await matches(_tool, _digest) ||
          !await _clearKeychain()) {
        throw const InstallIssue('未能清除钥匙串中的密钥，请使用完整的安全签名版本重试。');
      }
    }
    await directory.delete(recursive: true);
  }
}

/// Bound the wait for both the helper and inherited pipes. Never reuse the
/// account lock while the helper can still modify an encrypted session.
Future<int> waitForSigner(
  Process child,
  Future<void> pipes,
  Duration timeout,
) async {
  try {
    final result = await child.exitCode.timeout(timeout);
    await pipes.timeout(const Duration(seconds: 8));
    return result;
  } on TimeoutException {
    child.kill();
    try {
      await child.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      child.kill(ProcessSignal.sigkill);
      await child.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () => -1,
      );
    }
    throw const InstallIssue('签名组件等待超时，请确认手机连接后重试。');
  }
}
