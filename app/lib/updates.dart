part of 'controller.dart';

/// Keep in step with `version:` in pubspec.yaml (checked by update_test).
const appVersion = '0.4.15';

/// The helper only retires the previous bundle after this exact process
/// opens the library and renders its first frame.
Future<void> confirmWindowsUpdate(String? ticket) async {
  if (!Platform.isWindows ||
      ticket == null ||
      !RegExp(r'^[a-f0-9]{32}$').hasMatch(ticket)) {
    return;
  }
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  final file = File(
    p.join(Directory.systemTemp.path, 'inspiration-ready-$ticket'),
  );
  final pending = File('${file.path}.new')..createSync(exclusive: true);
  pending.writeAsStringSync('$pid', flush: true);
  pending.renameSync(file.path);
}

void checkWindowsProgramFolder(Directory program, Directory library) {
  const warning = UpdateException('程序目录与文案库或模型目录重叠，请将新版完整解压到单独的文件夹，原目录请保留。');
  final root = program.resolveSymbolicLinksSync();
  for (final dir in [
    library,
    if (Platform.environment['INSPIRATION_RUNTIME'] case final String path)
      if (p.isAbsolute(path)) Directory(path),
  ]) {
    final data = dir.existsSync()
        ? dir.resolveSymbolicLinksSync()
        : p.normalize(dir.absolute.path);
    if (p.equals(root, data) || p.isWithin(root, data)) throw warning;
  }
  if (!File(p.join(root, 'portable-files.json')).existsSync()) {
    throw const UpdateException('原程序缺少文件清单，无法安全覆盖。请将新版完整解压到单独的文件夹，原目录请保留。');
  }
}

String get _updatePlatform => switch (defaultTargetPlatform) {
  TargetPlatform.android => 'android',
  TargetPlatform.iOS => 'ios',
  TargetPlatform.windows => 'windows',
  TargetPlatform.macOS => 'macos',
  _ => 'other',
};

/// Update state shown in Settings and the sidebar. All failures are quiet
/// during automatic checks; a manual check explains what happened.
class AppUpdates {
  final LibraryModel _m;
  final UpdateChecker? checker;
  UpdateOffer? offer;
  String message = '';
  bool _networkFailed = false;
  int _received = 0;
  int? _total;
  bool _systemDownloading = false;
  bool _systemPaused = false;
  bool _systemCancelRequested = false;

  String get transferLabel {
    final total = _total ?? offer?.downloadBytes;
    final size = total == null ? '' : ' / ${_formatMB(total)}';
    if (_systemPaused) return '已下载 ${_formatMB(_received)}$size（后台等待网络）';
    if (_systemDownloading) return '已下载 ${_formatMB(_received)}$size（可锁屏继续）';
    return '已下载 ${_formatMB(_received)}$size';
  }

  // Only offer the exact project release asset. Never send a failed
  // signature check or an arbitrary manifest URL to an external browser.
  Uri? get browserDownload {
    final item = offer;
    if (!_networkFailed || item == null || _updatePlatform != 'android')
      return null;
    final version = item.version.replaceFirst(RegExp('^[vV]'), '');
    if (!RegExp(r'^\d+\.\d+\.\d+([-+][0-9A-Za-z.-]+)?$').hasMatch(version))
      return null;
    final official = Uri.https(
      'github.com',
      '/$updateRepository/releases/download/v$version/SwipeFile-Android-$version.apk',
    );
    return official == item.download ? official : null;
  }

  Future<void> openBrowserDownload() async {
    final url = browserDownload;
    if (url == null || downloading) return;
    try {
      if (await native.invokeMethod<bool>('openUrl', url.toString()) == false) {
        throw const FormatException();
      }
    } catch (_) {
      message = '未能打开浏览器，请在灵感库的 GitHub 发布页下载安卓 APK。';
      _m._notify();
    }
  }

  bool checking = false, upToDate = false;
  double? progress;
  UpdateCancel? _cancel;
  bool _notesPending = false;
  AppUpdates(this._m, this.checker) {
    if (_m.preview || !_m.automaticUpdates || _notesVersion != appVersion)
      return;
    final db = _m.library;
    final seen = db.setting(_seenVersionKey);
    // 0.4.9 and earlier had no version marker. Check durable local setup
    // BEFORE start() creates the first guide or phone onboarding finishes.
    final legacy =
        db.hasSetting('welcome.v2') ||
        db.hasSetting(db.desktop ? 'guide.v2' : 'phone.setup.v1');
    if (seen == null && !legacy) {
      db.setSetting(_seenVersionKey, appVersion);
    } else {
      _notesPending = seen == null || compareVersions(appVersion, seen) > 0;
    }
  }

  bool get downloading => _cancel != null;

  /// Android, Windows and the Mac install in place; iPhone only links.
  bool get canInstall =>
      offer?.installable == true &&
      const {'android', 'windows', 'macos'}.contains(_updatePlatform);

  bool _started = false;
  void mainScreenReady() {
    if (!_m.automaticUpdates || checker == null || _started || _m._closed)
      return;
    _started = true;
    unawaited(autoCheck());
    if (_notesPending) _m._notify();
    if (_m.library.desktop && !_m.preview) {
      _m._timers.add(
        Timer.periodic(UpdateChecker.interval, (_) => unawaited(autoCheck())),
      );
    }
  }

  void returnedToForeground() {
    if (_started && !_m._closed && !_pending) {
      unawaited(autoCheck());
    }
    if (_updatePlatform == 'android' && _started && !_m._closed && !downloading) {
      unawaited(_resumeAndroidDownload());
    }
  }

  bool _pending = false, _showing = false;
  // The iPhone package is installed from its paired computer. It has a
  // release page but no standalone download and still deserves an alert.
  bool get _canNotify =>
      offer != null && (canInstall || _updatePlatform == 'ios');
  bool get promptPending =>
      !_showing &&
      !downloading &&
      ((_started && _notesPending) || (_pending && _canNotify && !checking));

  Future<void> autoCheck() async {
    final c = checker;
    if (c == null || checking || downloading || _showing) return;
    checking = true;
    try {
      // Do not stack an offer for the next release on top of this one.
      // Keep its settings badge and allow the next foreground check.
      final showingNotes = _notesPending;
      final found = await c.checkAutomatically();
      if (!_m._closed) {
        // Keep the last known offer so red dots stay visible even when offline
        // or after the user tapped "稍后提醒". Re-prompt on every new launch /
        // foreground return while an update is still available.
        offer = found ?? c.savedOffer;
        upToDate = false;
        _pending = !showingNotes && found != null && _canNotify;
      }
    } on UpdateException {
      // A background check must not interrupt work when offline.
    } finally {
      checking = false;
      _m._notify();
    }
    if (_updatePlatform == 'android' && !downloading && !_m._closed) {
      unawaited(_resumeAndroidDownload());
    }
  }

  Future<void> showPrompt(BuildContext context) async {
    if (!promptPending) return;
    if (_notesPending) {
      _showing = true;
      try {
        final read = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) =>
              const PopScope(canPop: false, child: _InstalledRelease()),
        );
        if (read == true && !_m._closed) {
          _m.library.setSetting(_seenVersionKey, appVersion);
          _notesPending = false;
        }
      } finally {
        _showing = false;
        _m._notify();
      }
      return;
    }
    _pending = false;
    final item = offer!;
    _showing = true;
    message = '';
    try {
      final showInstructions = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdatePrompt(this, item),
      );
      if (showInstructions == true && context.mounted && !_m._closed) {
        await showIosUpdateGuide(context);
      }
    } finally {
      _showing = false;
      _m._notify();
    }
  }

  Future<void> showIosUpdateGuide(BuildContext context) async {
    final item = offer;
    if (item == null || !context.mounted || _m._closed) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('更新 iPhone 上的灵感库'),
        content: Text(
          'iPhone 版采用个人签名安装，无法在手机上直接覆盖安装。请按以下两步操作：\n\n'
          '1. 先把已配对电脑上的灵感库更新到 ${item.version}。\n'
          '2. 在电脑上打开“设置 → 设备连接 → 管理 iPhone 续签”，沿用原 Apple 账户点击“手动续签”，即可覆盖更新到新版。\n\n'
          '原有文案、文件夹和配对信息都会完整保留。',
        ),
        actions: [
          TextButton(onPressed: openNotes, child: const Text('查看发布说明')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> checkNow() async {
    final c = checker;
    if (c == null || checking || downloading) return;
    _pending = false;
    checking = true;
    message = '';
    _networkFailed = false;
    upToDate = false;
    _m._notify();
    try {
      offer = await c.check();
      upToDate = offer == null;
    } on UpdateException catch (e) {
      message = e.message;
    } finally {
      checking = false;
      _m._notify();
    }
    if (_updatePlatform == 'android' && !downloading && !_m._closed) {
      unawaited(_resumeAndroidDownload());
    }
  }

  void cancel() {
    if (_systemDownloading) {
      _systemCancelRequested = true;
      unawaited(
        native.invokeMethod<bool>('cancelUpdateDownload', true).catchError((_) => null),
      );
    }
    _cancel?.cancel();
  }

  Future<void> openNotes() async {
    final page = offer?.page;
    if (page == null || page.scheme != 'https') return;
    if (_m.library.desktop) {
      try {
        await _m.openDesktopUrl(page);
      } on Object {
        message = '无法打开更新说明，请检查默认浏览器。';
        _m._notify();
      }
    } else {
      await native.invokeMethod('openUrl', page.toString());
    }
  }

  Future<void> install() async {
    final target = offer;
    if (target == null || !canInstall) return;
    _pending = false;
    await installOffer(target);
  }

  /// [relaunch] is one extra argument for the restarted app (startup check).
  Future<void> installOffer(UpdateOffer target, {String? relaunch}) async {
    final c = checker;
    if (c == null || downloading) return;
    Directory? downloadFolder;
    bool handedOff = false;
    final cancel = _cancel = UpdateCancel();
    message = '';
    _networkFailed = false;
    _received = 0;
    _total = target.downloadBytes;
    bool handedToAndroid = false;
    progress = 0;
    _m._notify();
    try {
      // Android's FileProvider exposes only files/updates and cache/updates.
      // Never let the remote URL pick a local path or extension.
      final android = _updatePlatform == 'android';
      final name = android ? 'update.apk' : 'update.zip';
      final folder = android
          ? Directory(p.join(_m.library.root.parent.path, 'updates'))
          : Directory.systemTemp.createTempSync('inspiration-update-');
      if (android) {
        if (FileSystemEntity.isLinkSync(folder.path)) {
          throw const UpdateException('更新目录不可用，请检查本机存储后重试。');
        }
        folder.createSync(recursive: true);
      } else {
        downloadFolder = folder;
      }
      final File file;
      if (android) {
        final systemFile = await _downloadWithAndroidManager(target, cancel);
        if (_m._closed) return;
        file = systemFile ?? await c.download(
          target,
          File(p.join(folder.path, name)),
          cancel: cancel,
          onProgress: (got, total) {
            _received = got;
            _total = total ?? target.downloadBytes;
            progress = _total == null || _total! <= 0
                ? null
                : (got / _total!).clamp(0.0, 1.0);
            _m._notify();
          },
        );
      } else {
        file = await c.download(
          target,
          File(p.join(folder.path, name)),
          cancel: cancel,
          onProgress: (got, total) {
            _received = got;
            _total = total ?? target.downloadBytes;
            progress = _total == null || _total! <= 0
                ? null
                : (got / _total!).clamp(0.0, 1.0);
            _m._notify();
          },
        );
      }
      switch (_updatePlatform) {
        case 'android':
          handedToAndroid = true;
          final action = await native.invokeMethod<String>(
            'installUpdate',
            file.path,
          );
          if (action == 'settings') {
            message = '请在系统设置中开启“允许来自此来源”，然后返回灵感库再点“立即更新”。';
          } else if (action != 'installer') {
            message = '安装包已下载，未能打开系统安装器。请重试。';
          }
        case 'windows':
          await _replaceWindows(file, relaunch: relaunch);
          handedOff = true;
        case 'macos':
          await _replaceMac(file);
      }
    } on UpdateException catch (e) {
      message = e.message;
      _networkFailed = e.canUseBrowser;
    } on FileSystemException {
      message = '无法保存安装包，请检查设备可用空间后重试。';
    } on PlatformException catch (e) {
      message = switch (e.code) {
        'signature' => '安装包签名与当前应用不一致。请保留原应用，使用原安装渠道更新。',
        'package' => '安装包与当前应用不匹配。已停止更新，请保留原应用。',
        'invalid' => '系统无法识别这个安装包，请重新下载。',
        _ => e.message ?? '系统未能打开安装器，请重试。',
      };
    } catch (_) {
      message = _updatePlatform != 'android'
          ? '未能完成更新，原版本不受影响。'
          : handedToAndroid
          ? '安装包已下载，系统未能打开安装器。请重试。'
          : '未能准备安装包，请检查可用空间及网络后重试。';
    } finally {
      if (!handedOff && const {'windows', 'macos'}.contains(_updatePlatform)) {
        try {
          downloadFolder?.deleteSync(recursive: true);
        } on FileSystemException {}
      }
      _systemDownloading = false;
      _systemPaused = false;
      _systemCancelRequested = false;
      _cancel = null;
      progress = null;
      _m._notify();
    }
  }

  Future<File?> _downloadWithAndroidManager(
    UpdateOffer target,
    UpdateCancel cancel,
  ) async {
    final url = target.download?.toString();
    final expectedSha = target.sha256;
    if (url == null || expectedSha == null) return null;
    Map<Object?, Object?>? status;
    try {
      final raw = await native.invokeMethod<Map<Object?, Object?>>(
        'startUpdateDownload',
        {'url': url, 'sha256': expectedSha, 'version': target.version},
      );
      status = raw;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == 'unavailable' || e.code == 'invalid') return null;
      rethrow;
    }
    if (status == null) return null;
    _systemDownloading = true;
    _m._notify();
    return _awaitAndroidDownload(target, expectedSha, cancel, initial: status);
  }

  Future<void> _resumeAndroidDownload() async {
    final target = offer;
    if (target == null ||
        target.download == null ||
        target.sha256 == null ||
        downloading ||
        _m._closed) {
      return;
    }
    Map<Object?, Object?>? status;
    try {
      status = await native.invokeMethod<Map<Object?, Object?>>(
        'updateDownloadStatus',
      );
    } on Object {
      return;
    }
    if (status == null || downloading || _m._closed) return;
    final state = status['state'];
    final activeUrl = status['url'];
    final activeSha = status['sha256'];
    if (state != 'running' ||
        activeUrl != target.download.toString() ||
        activeSha != target.sha256) {
      return;
    }
    final cancel = _cancel = UpdateCancel();
    _systemDownloading = true;
    _systemCancelRequested = false;
    message = '';
    _networkFailed = false;
    _m._notify();
    try {
      final file = await _awaitAndroidDownload(
        target,
        target.sha256!,
        cancel,
        initial: status,
      );
      if (file == null || _m._closed) return;
      final action = await native.invokeMethod<String>('installUpdate', file.path);
      if (action == 'settings') {
        message = '请在系统设置中开启“允许来自此来源”，然后返回灵感库再点“立即更新”。';
      } else if (action != 'installer') {
        message = '安装包已下载完成，请点击“立即更新”继续安装。';
      }
    } on UpdateException catch (e) {
      message = e.message;
      _networkFailed = e.canUseBrowser;
    } on PlatformException catch (e) {
      message = e.code == 'background'
          ? '安装包已在后台下载完成，请点“立即更新”安装。'
          : (e.message ?? '未能打开系统安装器，请重试。');
    } finally {
      _systemDownloading = false;
      _systemPaused = false;
      _systemCancelRequested = false;
      _cancel = null;
      progress = null;
      _m._notify();
    }
  }

  Future<File?> _awaitAndroidDownload(
    UpdateOffer target,
    String expectedSha,
    UpdateCancel cancel, {
    required Map<Object?, Object?> initial,
  }) async {
    var status = initial;
    while (true) {
      if (_m._closed) return null;
      if (cancel.cancelled || _systemCancelRequested) {
        await native
            .invokeMethod<bool>('cancelUpdateDownload', true)
            .catchError((_) => null);
        throw const UpdateException('已取消下载。');
      }
      final state = status['state'] as String?;
      final received = (status['received'] as num?)?.toInt() ?? 0;
      final rawTotal = (status['total'] as num?)?.toInt() ?? -1;
      final total = rawTotal > 0 ? rawTotal : target.downloadBytes;
      _received = received;
      _total = total;
      _systemPaused = status['paused'] == true;
      progress = total == null || total <= 0
          ? null
          : (received / total).clamp(0.0, 1.0);
      _m._notify();

      if (state == 'successful') {
        final path = status['path'] as String?;
        if (path == null || path.isEmpty) {
          await native
              .invokeMethod<bool>('cancelUpdateDownload', true)
              .catchError((_) => null);
          throw const UpdateException(
            '后台下载未找到安装包，请重试或使用浏览器下载。',
            canUseBrowser: true,
          );
        }
        final file = File(path);
        final digest = await sha256.bind(file.openRead()).first;
        if (cancel.cancelled || _systemCancelRequested) {
          await native
              .invokeMethod<bool>('cancelUpdateDownload', true)
              .catchError((_) => null);
          throw const UpdateException('已取消下载。');
        }
        if (digest.toString() != expectedSha) {
          await native
              .invokeMethod<bool>('cancelUpdateDownload', true)
              .catchError((_) => null);
          throw const UpdateException('下载的文件未通过校验，未安装。');
        }
        await native
            .invokeMethod<bool>('clearUpdateDownload')
            .catchError((_) => null);
        return file;
      }
      if (state == 'failed') {
        await native
            .invokeMethod<bool>('cancelUpdateDownload', true)
            .catchError((_) => null);
        throw const UpdateException(
          '后台下载失败，请检查网络或使用浏览器下载。',
          canUseBrowser: true,
        );
      }
      if (state == 'none') {
        throw const UpdateException('后台下载任务已中断，请重试。', canUseBrowser: true);
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final next = await native.invokeMethod<Map<Object?, Object?>>(
        'updateDownloadStatus',
      );
      status = next ?? const {'state': 'none'};
    }
  }

  // Windows: unpack next to the program folder (same volume, so the swap is
  // a rename), then a small PowerShell updater waits for this process to
  // exit, swaps the folders and starts the new exe. User data lives in
  // %LOCALAPPDATA% (or INSPIRATION_HOME) and is never touched.
  Future<void> _replaceWindows(File zip, {String? relaunch}) async {
    final program = File(Platform.resolvedExecutable).parent;
    checkWindowsProgramFolder(program, _m.library.root);
    final Directory staging;
    try {
      staging = program.parent.createTempSync(
        '${p.basename(program.path)}.new-',
      );
    } on FileSystemException {
      throw const UpdateException('程序目录无法写入，请将便携版移到有写入权限的文件夹后重试。');
    }
    try {
      // .NET reads UTF-8 archive entry names even on non-Chinese Windows.
      // Never interpolate paths into the command, including names with spaces.
      final shell = p.join(
        Platform.environment['SystemRoot'] ?? r'C:\Windows',
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe',
      );
      final unpacked = await Process.run(
        shell,
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r"$ErrorActionPreference='Stop'; Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($env:SWIPE_ZIP, $env:SWIPE_STAGE, [Text.Encoding]::UTF8)",
        ],
        environment: {'SWIPE_ZIP': zip.path, 'SWIPE_STAGE': staging.path},
        stdoutEncoding: null,
        stderrEncoding: null,
      );
      final source = Directory(p.join(staging.path, 'InspirationNext'));
      final updater = File(p.join(source.path, 'updater.ps1'));
      if (unpacked.exitCode != 0 ||
          !File(
            p.join(source.path, p.basename(Platform.resolvedExecutable)),
          ).existsSync() ||
          !updater.existsSync()) {
        if (staging.existsSync()) staging.deleteSync(recursive: true);
        throw const UpdateException('更新包内容不完整，未安装。');
      }
      final script = File(p.join(zip.parent.path, 'updater.ps1'));
      updater.copySync(script.path);
      final log = File(
        p.join(Directory.systemTemp.path, 'inspiration-update.log'),
      );
      log.writeAsStringSync(
        '${DateTime.now().toIso8601String()} app: starting updater ${script.path}\n',
        mode: FileMode.append,
        flush: true,
      );
      // Normal mode, not detached: a detached PowerShell has no console and
      // exits at once. The updater keeps running after this process exits.
      final process = await Process.start(
        shell,
        [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-File',
          script.path,
          '-Handshake',
          '-Download',
          zip.path,
          '-WaitPid',
          '$pid',
          '-Source',
          source.path,
          '-Target',
          program.path,
          '-Exe',
          p.basename(Platform.resolvedExecutable),
          if (relaunch != null) ...[
            '-ArgumentBase64',
            base64.encode(utf8.encode(relaunch)),
          ],
        ],
        // Never inside the program folder, or it could not be renamed.
        workingDirectory: Directory.systemTemp.path,
      );
      // Starting PowerShell alone does not prove that execution policy
      // allowed the script or that this directory belongs exclusively to us.
      unawaited(process.stderr.drain<void>());
      try {
        final status = await process.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 90));
        if (status == 'UNSAFE') {
          throw const UpdateException(
            '程序目录含有额外或改动过的文件，已停止更新。请将新版完整解压到单独的文件夹，原目录请保留。',
          );
        }
        if (status != 'READY') {
          throw const UpdateException('更新包内容不完整，未安装。');
        }
      } catch (_) {
        process.kill();
        rethrow;
      }
    } catch (_) {
      try {
        staging.deleteSync(recursive: true);
      } on FileSystemException {}
      rethrow;
    }
    _m._quitForUpdate();
  }

  // Mac preview: unpack beside the running .app, check it is the same app,
  // then a detached shell waits for exit, swaps the bundles and reopens.
  Future<void> _replaceMac(File zip) async {
    final app = File(Platform.resolvedExecutable).parent.parent.parent;
    if (!app.path.endsWith('.app')) {
      throw const UpdateException('请从应用程序包运行后再更新。');
    }
    final data = _m.library.root.resolveSymbolicLinksSync();
    final bundle = app.resolveSymbolicLinksSync();
    if (p.equals(bundle, data) || p.isWithin(bundle, data)) {
      throw const UpdateException('文案库在程序包内，请保留原程序，另行解压新版。');
    }
    final Directory staging;
    try {
      staging = app.parent.createTempSync('.swipe-update-');
    } on FileSystemException {
      throw const UpdateException('应用目录无法写入，请将灵感库移到可写入的位置再更新。');
    }
    try {
      final unpacked = await Process.run('/usr/bin/ditto', [
        '-x',
        '-k',
        zip.path,
        staging.path,
      ]);
      final bundles = staging
          .listSync(followLinks: false)
          .whereType<Directory>()
          .where((d) => d.path.endsWith('.app'))
          .toList();
      const invalid = UpdateException('更新包内容或签名不正确，未安装。');
      if (unpacked.exitCode != 0 || bundles.length != 1) throw invalid;
      final replacement = bundles.single;
      Future<String> value(Directory dir, String key) async {
        final result = await Process.run('/usr/bin/plutil', [
          '-extract',
          key,
          'raw',
          p.join(dir.path, 'Contents', 'Info.plist'),
        ]);
        final text = (result.stdout as String).trim();
        if (result.exitCode != 0 || text.isEmpty) throw invalid;
        return text;
      }

      final binary = p.basename(Platform.resolvedExecutable);
      if (await value(replacement, 'CFBundleIdentifier') !=
              await value(app, 'CFBundleIdentifier') ||
          await value(replacement, 'CFBundleExecutable') != binary ||
          (await Process.run('/bin/test', [
                '-x',
                p.join(replacement.path, 'Contents', 'MacOS', binary),
              ])).exitCode !=
              0 ||
          (await Process.run('/usr/bin/codesign', [
                '--verify',
                '--deep',
                '--strict',
                replacement.path,
              ])).exitCode !=
              0) {
        throw invalid;
      }
      await startMacReplace(
        waitPid: pid,
        replacement: replacement.path,
        app: app.path,
        staging: staging.path,
      );
    } catch (_) {
      try {
        staging.deleteSync(recursive: true);
      } on FileSystemException {}
      rethrow;
    }
    try {
      zip.deleteSync();
      zip.parent.deleteSync();
    } on FileSystemException {}
    _m._quitForUpdate();
  }
}

Future<void> confirmMacUpdate(String token) async {
  if (!RegExp(r'^\.swipe-update-[a-zA-Z0-9_-]+$').hasMatch(token)) return;
  final app = File(Platform.resolvedExecutable).parent.parent.parent;
  final folder = p.join(app.parent.path, token);
  if (File(p.join(folder, 'started')).readAsStringSync() != '$pid') return;
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  final pending = File(p.join(folder, 'ready.new'))
    ..createSync(exclusive: true);
  pending.writeAsStringSync('$pid', flush: true);
  pending.renameSync(p.join(folder, 'ready'));
}

/// The staging directory is private and on the same volume as the bundle.
/// Keep the old app until the native host and the Flutter frame agree on a PID.
Future<Process> startMacReplace({
  required int waitPid,
  required String replacement,
  required String app,
  required String staging,
  List<String> open = const ['/usr/bin/open', '-n', '-W'],
  int attempts = 600,
}) => Process.start('/bin/sh', [
  '-c',
  r'''
pid=$1; new=$2; app=$3; staging=$4; limit=$5; shift 5
token=${staging##*/}
old="$staging/previous.app"
[ ! -e "$old" ] && [ ! -L "$old" ] || exit 1
i=0
while kill -0 "$pid" 2>/dev/null; do
  [ "$i" -lt "$limit" ] || exit 1
  /bin/sleep 0.1; i=$((i+1))
done
/bin/mv "$app" "$old" || { "$@" "$app" --args --update-rolled-back; exit 1; }
if /bin/mv "$new" "$app"; then
  "$@" "$app" --args "--swipe-update=$token" &
  launcher=$!
  i=0
  while [ "$i" -lt "$limit" ]; do
    if [ -s "$staging/ready" ] && /usr/bin/cmp -s "$staging/started" "$staging/ready"; then
      /bin/rm -rf "$old"
      /bin/rm -f "$staging/started" "$staging/ready"
      /bin/rmdir "$staging"
      exit 0
    fi
    kill -0 "$launcher" 2>/dev/null || break
    /bin/sleep 0.1; i=$((i+1))
  done
  # Only stop the process launched with our unique token, never a later
  # process which happened to reuse its PID.
  if [ -s "$staging/started" ]; then
    child=$(/bin/cat "$staging/started")
    case "$child" in ''|*[!0-9]*) exit 1;; esac
    case "$(/bin/ps -ww -p "$child" -o command=)" in
      *"--swipe-update=$token"*)
        kill "$child" 2>/dev/null || :
        i=0
        while kill -0 "$child" 2>/dev/null; do
          [ "$i" -lt 50 ] || exit 1
          /bin/sleep 0.1; i=$((i+1))
        done;;
    esac
  fi
  /bin/mv "$app" "$new" || exit 1
fi
[ ! -e "$app" ] && [ ! -L "$app" ] || exit 1
/bin/mv "$old" "$app" || exit 1
"$@" "$app" --args --update-rolled-back
exit 1
''',
  'replace',
  '$waitPid',
  replacement,
  app,
  staging,
  '$attempts',
  ...open,
], mode: ProcessStartMode.detached);

String _formatMB(int bytes) {
  if (bytes > 0 && bytes < 10000) return '< 0.01 MB';
  final n = (bytes / 1000000)
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'\.?0+$'), '');
  return '$n MB';
}

class _VersionSummary extends StatelessWidget {
  final UpdateOffer item;
  final bool settings;
  const _VersionSummary(this.item, {this.settings = false});

  @override
  Widget build(BuildContext context) {
    final old = item.previousVersion == appVersion ? item.previousBytes : null;
    const sub = TextStyle(fontSize: 13, height: 1.45, color: Color(0xff58595e));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '当前版本 $appVersion',
              style: sub.copyWith(decoration: TextDecoration.lineThrough),
            ),
            Text(
              settings ? '有新版本 ${item.version}' : '灵感库 ${item.version}',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        if (item.appBytes != null || item.downloadBytes != null) ...[
          const SizedBox(height: 8),
          if (item.appBytes case final int size)
            Text(
              old == null
                  ? '新版展开约 ${_formatMB(size)}'
                  : '展开大小  ${_formatMB(old)} → ${_formatMB(size)}',
              style: sub,
            ),
          if (item.downloadBytes case final int bytes)
            Text('需下载 ${_formatMB(bytes)}', style: sub),
        ],
      ],
    );
  }
}

class _UpdatePrompt extends StatelessWidget {
  const _UpdatePrompt(this.updates, this.item);
  final AppUpdates updates;
  final UpdateOffer item;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates._m,
    builder: (context, _) {
      final busy = updates.downloading;
      final progress = updates.progress;
      return PopScope(
        canPop: !busy,
        child: AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 24,
          ),
          constraints: const BoxConstraints(maxWidth: 420),
          title: Row(
            children: [
              Image.asset('assets/icon.png', width: 42, height: 42),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  '发现新版本',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _VersionSummary(item),
              if (_updatePlatform == 'ios') ...[
                const SizedBox(height: 10),
                const Text('需要在原电脑上安装，点“立即更新”查看步骤。'),
              ],
              if (item.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  item.notes.trim(),
                  style: const TextStyle(fontSize: 15, height: 1.55),
                ),
              ],
              if (busy) ...[
                const SizedBox(height: 18),
                LinearProgressIndicator(value: progress),
                const SizedBox(height: 8),
                Text(
                  updates.transferLabel,
                  style: const TextStyle(fontSize: 13),
                ),
              ],
              if (updates.message.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  updates.message,
                  style: const TextStyle(fontSize: 14, height: 1.5),
                ),
              ],
            ],
          ),
          actions: [
            if (!busy && updates.browserDownload != null)
              TextButton(
                onPressed: updates.openBrowserDownload,
                child: const Text('用浏览器下载'),
              ),
            if (busy)
              TextButton(onPressed: updates.cancel, child: const Text('取消下载'))
            else ...[
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('稍后提醒'),
              ),
              FilledButton(
                onPressed: () async {
                  if (_updatePlatform == 'ios') {
                    Navigator.pop(context, true);
                    return;
                  }
                  await updates.install();
                  if (context.mounted &&
                      updates.message.isEmpty &&
                      ModalRoute.isCurrentOf(context) == true) {
                    Navigator.of(context).pop();
                  }
                },
                child: const Text('立即更新'),
              ),
            ],
          ],
        ),
      );
    },
  );
}
