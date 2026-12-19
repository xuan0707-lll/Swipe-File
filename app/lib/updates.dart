part of 'controller.dart';

/// Keep in step with `version:` in pubspec.yaml (checked by update_test).
const appVersion = '0.4.6';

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
  bool checking = false, upToDate = false;
  double? progress;
  UpdateCancel? _cancel;
  AppUpdates(this._m, this.checker);

  bool get downloading => _cancel != null;

  /// Android, Windows and the Mac install in place; iPhone only links.
  bool get canInstall =>
      offer?.installable == true &&
      const {'android', 'windows', 'macos'}.contains(_updatePlatform);

  Future<void> autoCheck() async {
    final c = checker;
    if (c == null || checking) return;
    try {
      final found = await c.checkAutomatically();
      if (found != null) offer = found;
    } catch (_) {}
    _m._notify();
  }

  Future<void> checkNow() async {
    final c = checker;
    if (c == null || checking) return;
    checking = true;
    message = '';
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
  }

  void cancel() => _cancel?.cancel();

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
    progress = 0;
    _m._notify();
    try {
      final name = target.download!.pathSegments.lastWhere(
        (s) => s.isNotEmpty,
        orElse: () => 'update',
      );
      final folder = Directory.systemTemp.createTempSync('inspiration-update-');
      downloadFolder = folder;
      final file = await c.download(
        target,
        File(p.join(folder.path, name)),
        cancel: cancel,
        onProgress: (got, total) {
          progress = total == null || total == 0 ? null : got / total;
          _m._notify();
        },
      );
      switch (_updatePlatform) {
        case 'android':
          await native.invokeMethod('installUpdate', file.path);
        case 'windows':
          await _replaceWindows(file, relaunch: relaunch);
          handedOff = true;
        case 'macos':
          await _replaceMac(file);
      }
    } on UpdateException catch (e) {
      message = e.message;
    } on PlatformException catch (e) {
      message = e.message ?? '未能打开安装程序。';
    } catch (_) {
      message = '未能完成更新，原版本不受影响。';
    } finally {
      if (!handedOff && _updatePlatform == 'windows') {
        try {
          downloadFolder?.deleteSync(recursive: true);
        } on FileSystemException {}
      }
      _cancel = null;
      progress = null;
      _m._notify();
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
    final staging = Directory('${app.path}.new');
    if (staging.existsSync()) staging.deleteSync(recursive: true);
    staging.createSync();
    final unpacked = await Process.run('/usr/bin/ditto', [
      '-x',
      '-k',
      zip.path,
      staging.path,
    ]);
    final bundles = staging.listSync().whereType<Directory>().where(
      (d) => d.path.endsWith('.app'),
    );
    String id(String bundle) =>
        (Process.runSync('/usr/bin/plutil', [
                  '-extract',
                  'CFBundleIdentifier',
                  'raw',
                  p.join(bundle, 'Contents', 'Info.plist'),
                ]).stdout
                as String)
            .trim();
    if (unpacked.exitCode != 0 ||
        bundles.length != 1 ||
        id(bundles.single.path) != id(app.path)) {
      staging.deleteSync(recursive: true);
      throw const UpdateException('更新包内容不完整，未安装。');
    }
    await startMacReplace(
      waitPid: pid,
      replacement: bundles.single.path,
      app: app.path,
      staging: staging.path,
    );
    _m._quitForUpdate();
  }
}

/// Detached: wait for [waitPid] to exit, move [app] aside, move
/// [replacement] into place, reopen it. Restores the old bundle on failure.
Future<Process> startMacReplace({
  required int waitPid,
  required String replacement,
  required String app,
  required String staging,
  List<String> open = const ['/usr/bin/open'],
}) => Process.start('/bin/sh', [
  '-c',
  r'''
pid=$1; new=$2; app=$3; staging=$4; shift 4
i=0
while kill -0 "$pid" 2>/dev/null && [ $i -lt 600 ]; do sleep 0.1; i=$((i+1)); done
old="$app.old.$$"
mv "$app" "$old" || exit 1
if mv "$new" "$app"; then
  rm -rf "$old" "$staging"
  "$@" "$app"
else
  mv "$old" "$app"
  exit 1
fi
''',
  'replace',
  '$waitPid',
  replacement,
  app,
  staging,
  ...open,
], mode: ProcessStartMode.detached);
