part of 'controller.dart';

/// Keep in step with `version:` in pubspec.yaml (checked by update_test).
const appVersion = '0.4.9';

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

  bool _started = false;
  void mainScreenReady() {
    if (!_m.automaticUpdates || checker == null || _started || _m._closed)
      return;
    _started = true;
    unawaited(autoCheck());
    if (!_m.preview) {
      _m._timers.add(
        Timer.periodic(UpdateChecker.interval, (_) => unawaited(autoCheck())),
      );
    }
  }

  bool _pending = false, _showing = false;
  bool get promptPending => _pending && canInstall && !checking && !downloading;

  // Remember presentation across restarts, even if another build arrives today.
  bool _recentlyShown() {
    final stamp = _m.library.setting('update.lastPrompt');
    final then = DateTime.tryParse(stamp ?? '');
    final now = checker!.clock();
    return then != null &&
        !then.isAfter(now) &&
        now.difference(then) < UpdateChecker.interval;
  }

  void _remember() {
    _m.library.setSetting(
      'update.lastPrompt',
      checker!.clock().toUtc().toIso8601String(),
    );
  }

  Future<void> autoCheck() async {
    final c = checker;
    if (c == null || checking || downloading || _showing) return;
    checking = true;
    try {
      final found = await c.checkAutomatically();
      if (!_m._closed) {
        offer = found;
        upToDate = false;
        _pending = canInstall && !_recentlyShown();
      }
    } on UpdateException {
      // A background check must not interrupt work when offline.
    } finally {
      checking = false;
      _m._notify();
    }
  }

  Future<void> showPrompt(BuildContext context) async {
    if (!promptPending) return;
    _pending = false;
    final item = offer!;
    _showing = true;
    message = '';
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdatePrompt(this, item),
      );
    } finally {
      _showing = false;
      if (!_m._closed) _remember();
    }
  }

  Future<void> checkNow() async {
    final c = checker;
    if (c == null || checking || downloading) return;
    _pending = false;
    checking = true;
    message = '';
    upToDate = false;
    _m._notify();
    try {
      offer = await c.check();
      if (!_m._closed && offer != null) _remember();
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
          final action = await native.invokeMethod<String>(
            'installUpdate',
            file.path,
          );
          if (action == 'settings') {
            message = '请在系统设置中开启“允许来自此来源”，然后返回灵感库再点“立即更新”。';
          }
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
      if (!handedOff && const {'windows', 'macos'}.contains(_updatePlatform)) {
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
              Text(
                '灵感库 ${item.version}　·　当前版本 $appVersion',
                style: const TextStyle(fontSize: 14, color: Color(0xff58595e)),
              ),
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
                  progress == null
                      ? '正在下载…'
                      : '正在下载 ${(progress * 100).round()}%',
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
            if (busy)
              TextButton(onPressed: updates.cancel, child: const Text('取消下载'))
            else ...[
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('稍后提醒'),
              ),
              FilledButton(
                onPressed: () async {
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
