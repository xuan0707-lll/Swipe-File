import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:inspiration_core/update.dart';
import 'package:path/path.dart' as p;

int assertions = 0;
void check(bool ok, String s) {
  if (!ok) throw StateError(s);
  print('PASS ${++assertions} $s');
}

Future<bool> fails(Future<Object?> f, [String? contains]) async {
  try {
    await f;
    return false;
  } on UpdateException catch (e) {
    return contains == null || e.message.contains(contains);
  }
}

Future<void> main() async {
  // Semantic versions: numeric fields, pre-releases below the release.
  check(compareVersions('0.10.0', '0.9.9') > 0, '0.10.0 高于 0.9.9');
  check(compareVersions('v0.3.0', '0.3.0') == 0, '带 v 前缀的标签与版本号相同');
  check(compareVersions('0.3.0+7', '0.3.0+3') == 0, '构建号不参与比较');
  check(compareVersions('1.0.0-beta', '1.0.0') < 0, '预发布低于正式版');
  final ordered = [
    '1.0.0-alpha',
    '1.0.0-alpha.1',
    '1.0.0-alpha.beta',
    '1.0.0-beta',
    '1.0.0-beta.2',
    '1.0.0-beta.11',
    '1.0.0-rc.1',
    '1.0.0',
  ];
  check(
    [for (var i = 1; i < ordered.length; i++) compareVersions(ordered[i - 1], ordered[i]) < 0]
        .every((x) => x),
    '按语义化版本规范排列预发布标识',
  );
  check(compareVersions('0.2.2', '0.3') < 0, '缺省的补丁号按 0 计');

  final root = Directory.systemTemp.createTempSync('inspiration-update-');
  final payload = utf8.encode('新版便携包' * 40000);
  final digest = sha256.convert(payload).toString();
  final hits = <String>[];
  var agent = '';
  var latestVersion = '0.3.0';
  var serverDown = false;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final base = 'http://127.0.0.1:${server.port}';
  final release = File(p.join('test', 'fixtures', 'github_release_latest.json'))
      .readAsStringSync()
      .replaceAll('https://github.com/OWNER/REPO/releases/download/v0.3.0', '$base/dl');
  Map<String, Object> latestJson() => {
        'version': latestVersion,
        'notes': '新增 Windows 版',
        'assets': {
          'windows': {'url': '$base/dl/InspirationNext-win-x64.zip', 'sha256': digest},
          'macos': {'url': '$base/dl/InspirationNext-mac.zip', 'sha256': digest},
          'android': {'url': '$base/dl/InspirationNext.apk', 'sha256': 'f' * 64},
        },
      };
  server.listen((request) async {
    hits.add(request.uri.path);
    agent = request.headers.value(HttpHeaders.userAgentHeader) ?? '';
    final response = request.response;
    if (serverDown) {
      response.statusCode = 503;
    } else if (request.uri.path == '/redirect' || request.uri.path == '/loop' || request.uri.path == '/insecure') {
      response.statusCode = 302;
      response.headers.set(HttpHeaders.locationHeader, switch(request.uri.path) {
        '/loop' => '/loop',
        '/insecure' => 'http://192.0.2.1/blocked',
        _ => '/repos/OWNER/REPO/releases/latest',
      });
    } else if (request.uri.path == '/repos/OWNER/REPO/releases/latest') {
      response.headers.contentType = ContentType.json;
      response.write(release);
    } else if (request.uri.path == '/dl/latest.json') {
      response.write(jsonEncode(latestJson()));
    } else if (request.uri.path.startsWith('/dl/InspirationNext')) {
      response.contentLength = payload.length;
      // Send in chunks so progress and cancel can be observed.
      for (var i = 0; i < payload.length; i += 4096) {
        response.add(payload.sublist(i, (i + 4096).clamp(0, payload.length)));
        await response.flush();
      }
    } else {
      response.statusCode = 404;
    }
    await response.close();
  });

  var now = DateTime.utc(2026, 12, 18, 9);
  UpdateChecker checker(String platform, {String current = '0.2.2'}) => UpdateChecker(
        currentVersion: current,
        platform: platform,
        stateFile: File(p.join(root.path, 'state', '$platform.json')),
        releases: Uri.parse('$base/repos/OWNER/REPO/releases/latest'),
        clock: () => now,
      );

  try {
    check(latestReleaseUri().toString().startsWith('https://api.github.com/repos/') &&
            latestReleaseUri().path.endsWith('/releases/latest'),
        '默认从 GitHub releases/latest 检查');

    final windows = (await checker('windows').check())!;
    check(windows.version == '0.3.0' && windows.installable,
        '当前 0.2.2、最新 0.3.0 时提示更新');
    check(windows.download.toString().endsWith('InspirationNext-win-x64.zip') &&
            windows.sha256 == digest,
        'Windows 选中 Windows 便携包与它的 SHA-256');
    check(windows.notes == '新增 Windows 版' &&
            windows.page.toString() == 'https://github.com/OWNER/REPO/releases/tag/v0.3.0',
        '带上更新说明与发布页');
    check(agent.isNotEmpty, '请求带 User-Agent（GitHub API 要求）');
    final mac = (await checker('macos').check())!;
    check(mac.download.toString().endsWith('InspirationNext-mac.zip'), 'Mac 选中 Mac 包');
    final android = (await checker('android').check())!;
    check(android.download.toString().endsWith('.apk'), '安卓选中 APK');
    final ios = (await checker('ios').check())!;
    check(!ios.installable && ios.version == '0.3.0' && ios.page.host == 'github.com',
        'iPhone 只提示新版本并给出说明页，不下载');
    check(await checker('windows', current: '0.3.0').check() == null, '已是最新版本时不提示');
    check(await checker('windows', current: '0.4.0-beta.1').check() == null,
        '本机版本更高时不提示');
    check(await checker('linux').check() == null, '没有本平台文件时不提示');

    latestVersion = '0.3.0-rc.1';
    check(await checker('windows', current: '0.3.0-beta.2').check() != null &&
            await checker('windows').check() != null,
        '预发布版本也按语义化比较');
    latestVersion = '0.3.0';

    // Download: hash while streaming, reject a mismatch, keep nothing behind.
    final target = File(p.join(root.path, 'downloads', 'update.zip'));
    final progress = <int>[];
    final file = await checker('windows')
        .download(windows, target, onProgress: (got, total) => progress.add(got));
    check(file.path == target.path && sha256.convert(file.readAsBytesSync()).toString() == digest,
        '下载完成并通过 SHA-256 校验');
    check(progress.length > 1 && progress.last == payload.length, '下载过程报告进度');
    target.deleteSync();
    final forged = UpdateOffer(
      version: '0.3.0',
      notes: '',
      platform: 'android',
      download: android.download,
      sha256: android.sha256,
      page: android.page,
    );
    check(await fails(checker('android').download(forged, target), '校验'),
        'SHA-256 不符时拒绝');
    check(!target.existsSync() && !Directory(target.parent.path).listSync().any((e) => e is File),
        '校验失败不留下任何文件');
    final cancel = UpdateCancel();
    final cancelled = checker('windows').download(windows, target,
        cancel: cancel, onProgress: (got, _) => cancel.cancel());
    check(await fails(cancelled, '取消') && !target.existsSync(), '下载可取消，取消后不留文件');

    // Automatic checks: at most once per 24 hours, silent on failure.
    // Start from a fresh install: manual checks above also recorded a time.
    Directory(p.join(root.path, 'state')).deleteSync(recursive: true);
    hits.clear();
    final auto = checker('windows');
    check((await auto.checkAutomatically())?.version == '0.3.0', '自动检查发现新版本');
    final requests = hits.length;
    now = now.add(const Duration(hours: 23));
    final again = await auto.checkAutomatically();
    check(hits.length == requests && again?.version == '0.3.0',
        '24 小时内不重复请求，沿用上次结果');
    now = now.add(const Duration(hours: 2));
    serverDown = true;
    check(await auto.checkAutomatically() == null && hits.length > requests,
        '满 24 小时再次检查；离线或失败时静默');
    final failedAt = hits.length;
    now = now.add(const Duration(hours: 1));
    await auto.checkAutomatically();
    check(hits.length == failedAt, '失败也计入节流，不连续请求');
    check(await fails(auto.check(), '检查更新'), '手动检查失败时给出说明');
    serverDown = false;
    check(await auto.check() != null, '手动检查不受节流限制');
    final beforeRollback = hits.length;
    now = now.subtract(const Duration(days:2));
    await auto.checkAutomatically();
    check(hits.length > beforeRollback, '系统时间回拨时重新检查更新');
    UpdateChecker redirected(String path) => UpdateChecker(
      currentVersion:'0.2.2', platform:'windows',stateFile:File(p.join(root.path,'redirect.json')),
      releases:Uri.parse('$base/$path'));
    check(await redirected('redirect').check()!=null, '跟随合规的相对路径跳转');
    check(await fails(redirected('loop').check()), '跳转有次数上限');
    check(await fails(redirected('insecure').check()), '拒绝非本机 HTTP 跳转');
    check(await checker('windows', current: '0.3.0').checkAutomatically() == null,
        '升级后不再沿用旧提示');
  } finally {
    await server.close(force: true);
    root.deleteSync(recursive: true);
  }
  print('全部 $assertions 项通过。');
}
