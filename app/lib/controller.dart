import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_core/update.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';
import 'browser_bridge.dart';
import 'capture_shortcut.dart';
import 'shortcut_signer.dart';
import 'iphone_install.dart';
import 'iphone_panel.dart';
import 'iphone_signing.dart';
import 'palette.dart';

part 'about.dart';
part 'browser_inbox.dart';
part 'devices.dart';
part 'guide.dart';
part 'setup.dart';
part 'model_setup.dart';
part 'startup_check.dart';
part 'updates.dart';
part 'release_notes.dart';
part 'settings_desktop.dart';

const native = MethodChannel('inspiration.native');

/// Chrome keeps the unpacked directory in use and may create _metadata there.
/// Stage the signed bundle's runtime files outside both the app and the synced
/// documents. Only update a previous copy whose files are still unmodified.
Directory prepareBrowserExtension(Directory root, Directory source) {
  const names = [
    'manifest.json',
    'icon.png',
    'page.js',
    'bridge.js',
    'background.js',
    'popup.css',
    'popup.html',
    'popup.js',
  ];
  const conflict = '扩展目录已被占用或修改，请检查文案库旁的“浏览器”文件夹。';
  FileSystemEntityType type(FileSystemEntity entry) =>
      FileSystemEntity.typeSync(entry.path, followLinks: false);
  final parent = Directory(p.join(root.path, '浏览器'));
  final currentPath = Directory(p.join(parent.path, '灵感库网页扩展'));
  final legacy = Directory(p.join(parent.path, '灵感入库网页扩展'));
  final record = File(p.join(parent.path, '.inspiration-extension'));
  if (type(root) != FileSystemEntityType.directory) throw StateError(conflict);
  if (type(parent) == FileSystemEntityType.notFound) parent.createSync();
  if (type(parent) != FileSystemEntityType.directory)
    throw StateError(conflict);
  // Chrome remembers the original path. Keep it only for a managed copy
  // that passes the record and fingerprint checks below.
  final hasLegacy = type(legacy) != FileSystemEntityType.notFound;
  if (hasLegacy && type(currentPath) != FileSystemEntityType.notFound) {
    throw StateError(conflict);
  }
  final target = hasLegacy ? legacy : currentPath;
  List<String> fingerprints(Directory dir) {
    if (type(dir) != FileSystemEntityType.directory) throw StateError(conflict);
    return names.map((name) {
      final file = File(p.join(dir.path, name));
      if (type(file) != FileSystemEntityType.file) throw StateError(conflict);
      return sha256.convert(file.readAsBytesSync()).toString();
    }).toList();
  }

  if (type(source) != FileSystemEntityType.directory) {
    throw StateError('此版本没有内置扩展，请使用完整的桌面安装包。');
  }
  final expected = fingerprints(source);
  final existing = type(target) != FileSystemEntityType.notFound;
  // Keep the previous confirmed file set and the in-flight target. After a
  // crash the directory may contain either version of each individual file.
  final journal = File('${record.path}.pending');
  List<String>? readRecord(File file) {
    if (type(file) == FileSystemEntityType.notFound) return null;
    if (type(file) != FileSystemEntityType.file ||
        file.lengthSync() != names.length * 65 - 1)
      throw StateError(conflict);
    final hashes = file.readAsLinesSync();
    if (hashes.length != names.length ||
        hashes.any((v) => !RegExp(r'^[a-f0-9]{64}$').hasMatch(v)))
      throw StateError(conflict);
    return hashes;
  }

  void checkpoint(File file, List<String> hashes) {
    final stamp = parent.createTempSync('.record-');
    try {
      File(p.join(stamp.path, 'files'))
        ..writeAsStringSync(hashes.join('\n'), flush: true)
        ..renameSync(file.path);
    } finally {
      stamp.deleteSync(recursive: true);
    }
  }

  final previous = readRecord(record);
  final interrupted = readRecord(journal);
  if (existing) {
    if (previous == null && interrupted == null) throw StateError(conflict);
    final current = fingerprints(target);
    for (var i = 0; i < names.length; i++) {
      if (current[i] != previous?[i] &&
          current[i] != interrupted?[i] &&
          current[i] != expected[i])
        throw StateError(conflict);
    }
    // Commit a verified mixture before allowing a later version to replace
    // the journal, even if two consecutive upgrades are interrupted.
    if (previous?.join() != current.join()) checkpoint(record, current);
    if (current.join() == expected.join()) {
      if (interrupted != null) journal.deleteSync();
      return target;
    }
  }
  final stage = parent.createTempSync('.install-');
  try {
    for (final name in names) {
      File(p.join(source.path, name)).copySync(p.join(stage.path, name));
    }
    if (fingerprints(stage).join() != expected.join())
      throw StateError(conflict);
    checkpoint(journal, expected);
    if (existing) {
      for (final name in names.reversed) {
        File(p.join(stage.path, name)).renameSync(p.join(target.path, name));
      }
    } else {
      stage.renameSync(target.path);
    }
    checkpoint(record, expected);
    journal.deleteSync();
    return target;
  } finally {
    if (stage.existsSync()) stage.deleteSync(recursive: true);
  }
}

class Entry {
  final String id,
      documentId,
      title,
      platform,
      author,
      url,
      note,
      body,
      markdown,
      folder,
      status,
      revision;
  final bool favorite, pending, processing, canRetry;
  final DateTime date;
  Entry.doc(Document d) : this._display(_guideForDisplay(d), d.revision);
  Entry._display(Document d, this.revision)
    : id = d.id,
      documentId = d.id,
      title = d.displayTitle,
      platform = d.field('平台'),
      author = d.field('作者'),
      url = d.field('来源'),
      note = d.annotation,
      body = d.text,
      markdown = d.markdown,
      folder = d.folder,
      status = '已保存',
      favorite = d.favorite,
      pending = false,
      processing = false,
      canRetry = false,
      date = d.modified;
  Entry.task(
    Capture c,
    String phase,
    String error, {
    String? stage,
    int? position,
    bool exhausted = false,
  }) : id = c.id,
       documentId = c.key,
       title = c.note.isNotEmpty ? c.note : Uri.parse(c.url).host,
       platform = Uri.parse(c.url).host,
       url = c.url,
       note = c.note,
       body = '',
       author = '',
       markdown = '',
       folder = '待处理',
       processing = stage != null || phase == 'receiving',
       canRetry = stage == null && (phase == 'retry' || phase == 'local'),
       status =
           stage ??
           (error.isNotEmpty
               ? (phase == 'retry'
                     ? '$error ${exhausted ? '可手动重试' : '稍后自动重试'}'
                     : error)
               : position != null
               ? '等待处理 · 排队第 $position 条'
               : const {
                       'local': '已存到手机，等待同步',
                       'queued': '电脑已接收，等待处理',
                       'receiving': '正在取回文案',
                       'retry': '等待重试',
                     }[phase] ??
                     '等待处理'),
       revision = '',
       favorite = false,
       pending = true,
       date = DateTime.parse(c.createdAt).toLocal();
  bool get builtInGuide => id.startsWith('builtin-guide-');

  String get timeLabel {
    final now = DateTime.now();
    final delta = DateUtils.dateOnly(
      now,
    ).difference(DateUtils.dateOnly(date)).inDays;
    return switch (delta) {
      0 => '今天',
      1 => '昨天',
      _ => '${date.month}月${date.day}日',
    };
  }
}

class LibraryModel extends ChangeNotifier with WidgetsBindingObserver {
  final Library library;
  final bool preview;
  final bool automaticUpdates;
  final Processor? _processor;
  final _timers = <Timer>[];
  bool _draining = false;
  bool _closed = false, _syncing = false, _syncAgain = false;
  final _progress = <String, String>{};
  Future<void>? _opening;
  int _receiverEpoch = 0;
  bool _checkingNetwork = false;
  InboxServer? _server;
  InboxClient? _client;
  final _shortcutVerified = StreamController<void>.broadcast();
  bool _phoneRestored = false;
  bool get paired => _client != null;

  // Local setup is independent of the last sync time and never roams to
  // another phone with the Markdown library.
  bool get phoneReady => paired && library.setting('phone.setup.v1') == '1';
  void _finishPhoneSetup() {
    if (_closed || !paired) return;
    library.setSetting('phone.setup.v1', '1');
    library.setSetting('welcome.v2', '1');
    _startInGuide = true;
    _notify();
  }

  late final _shortcutSigner = ShortcutSigner();
  late final captureShortcut = CaptureShortcut(
    library.root,
    native,
    _requestShortcut,
  );
  Timer? _connection;
  List<Entry> items = [];
  late final AppUpdates updates;
  late final IphoneInstall iphone = IphoneInstall(
    Directory(p.join(library.root.path, 'iphone-install')),
    SidelightSigning(
      Directory(p.join(library.root.path, 'iphone-install', 'component')),
    ),
  );
  late final BrowserBridge browser = BrowserBridge(
    library.root,
    _submitWeb,
    extensionId: 'oglckcjhdcmambhjfpljiicofhkhbkci',
    onChanged: _notify,
  );

  Map<String, dynamic> _submitWeb(List<String> urls) {
    if (_closed || !library.desktop) throw StateError('请打开桌面应用');
    final receipt = importBrowserLinks(urls);
    if (!preview &&
        (receipt['results'] as List).any((r) => r['status'] == 'added')) {
      unawaited(_webSound());
    }
    return receipt;
  }

  Future<void> _webSound() async {
    try {
      await native.invokeMethod<bool>('playCaptureSound');
    } on MissingPluginException {
      // Hosts without the sound channel still accept links.
    } on PlatformException {
      // A missing audio output cannot invalidate a stored link.
    }
  }

  Future<void> _restoreBrowser() async {
    if (_closed || preview || !library.desktop || browser.running) return;
    try {
      await browser.restore();
    } catch (_) {
      // A previously paired desktop may be closing. Retry on the next poll.
    }
  }

  LibraryModel(
    this.library, {
    this.preview = false,
    this.automaticUpdates = true,
    Processor? processor,
    UpdateChecker? updateChecker,
  }) : _processor = processor {
    updates = AppUpdates(
      this,
      updateChecker ??
          (preview
              ? null
              : UpdateChecker(
                  currentVersion: appVersion,
                  platform: _updatePlatform,
                  stateFile: File(p.join(library.root.path, 'update.json')),
                )),
    );
    // A shortcut can run before Flutter has a scene or a method channel.
    // Import its durable queue before the first frame, even without a pairing.
    _importCaptures();
    _load();
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  // The updater replaces the program after this process exits.
  void _quitForUpdate() {
    _closed = true;
    unawaited(_server?.close());
    if (library.desktop && !preview) unawaited(browser.close());
    library.close();
    exit(0);
  }

  bool get connected => _connection?.isActive ?? false;
  String get deviceStatus => library.desktop
      ? (connected ? '已连接' : '等待连接')
      : (connected ? '刚刚已同步' : (_client == null ? '未配对' : '已配对'));

  // Sync is a series of short requests. Allow two missed 25-second polls
  // and repaint even when no document changed during the last exchange.
  void _recordConnection() {
    if (_closed) return;
    _connection?.cancel();
    _connection = Timer(const Duration(minutes: 1), _notify);
  }

  void _load() {
    if (_closed) return;
    final pending = library.pending;
    int waiting = pending
        .where((r) => r['phase'] == 'queued' && !_progress.containsKey(r['id']))
        .length;
    items = [
      for (final d in library.search()) Entry.doc(d),
      for (final row in pending)
        Entry.task(
          Capture.fromJson(jsonDecode(row['payload'])),
          row['phase'],
          row['error'],
          stage:
              _progress[row['id']] ??
              (row['phase'] == 'processing' ? row['error'] as String : null),
          position:
              library.desktop &&
                  row['phase'] == 'queued' &&
                  !_progress.containsKey(row['id'])
              ? waiting--
              : null,
          exhausted: library.desktop ? row['tries'] >= 5 : row['next'] == -1,
        ),
    ];
    notifyListeners();
  }

  void _importCaptures() {
    if (library.desktop) return;
    library.importInbox(Directory(p.join(library.root.parent.path, 'Inbox')));
  }

  void refresh() {
    _importCaptures();
    library.refresh();
    _load();
  }

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    if (!preview && Platform.isIOS) {
      native.setMethodCallHandler((call) async {
        if (call.method == 'captureShortcutVerified' && !_closed) {
          _shortcutVerified.add(null);
        }
        if (call.method == 'captureReady' && !_closed) {
          _importCaptures();
          _load();
          unawaited(syncNow());
        }
      });
    }
    if (!preview) installGuide();
    refresh();
    if (library.desktop &&
        !preview &&
        (Platform.isMacOS || Platform.isWindows)) {
      iphone.start();
      native.setMethodCallHandler((call) async {
        if (call.method == 'hotkeyCapture' && !_closed) {
          return captureFromHotkey(call.arguments as String? ?? '');
        }
        return null;
      });
    }
    if (library.desktop) {
      unawaited(_process());
      unawaited(_restoreBrowser());
      unawaited(_restoreListener());
      _timers.add(
        Timer.periodic(const Duration(seconds: 10), (_) {
          unawaited(_process());
          unawaited(_restoreBrowser());
          unawaited(_restoreListener());
        }),
      );
    } else {
      await _restorePairing();
      if (_closed) return;
      _phoneRestored = true;
      _notify();
      unawaited(syncNow());
      var polls = 0;
      _timers.add(
        Timer.periodic(const Duration(seconds: 5), (_) {
          if (_closed ||
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed)
            return;
          final full = ++polls % 5 == 0;
          if (full) refresh();
          if (!_syncing && (full || items.any((e) => e.pending))) {
            unawaited(syncNow());
          }
        }),
      );
    }
  }

  // Keychain can be temporarily unavailable on a cold background launch.
  Future<void> _restorePairing() async {
    if (_closed || preview || _client != null) return;
    try {
      final saved = await native.invokeMethod<String>('readKey');
      if (!_closed && saved != null && _client == null) {
        _client = InboxClient.restore(saved);
        _notify();
      }
    } catch (_) {}
  }

  Future<void> _resumeSync() async {
    await _restorePairing();
    if (!_closed) await syncNow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_closed) {
      refresh();
      if (library.desktop) {
        unawaited(_restoreListener());
        unawaited(_process());
      } else {
        unawaited(_resumeSync());
      }
    }
  }

  LocalWorker _worker({bool progress = false}) {
    final executable = File(Platform.resolvedExecutable).parent;
    final bundle = Platform.isWindows
        ? p.join(executable.path, 'data', 'worker', 'process.py')
        : p.join(executable.parent.path, 'Resources', 'worker', 'process.py');
    final script =
        File(bundle).existsSync() ||
            const bool.fromEnvironment('dart.vm.product')
        ? bundle
        : p.absolute('..', 'worker', 'process.py');
    // The Windows portable zip ships an embedded Python next to the exe.
    final embedded = p.join(executable.path, 'python', 'python.exe');
    final macPython = p.join(
      executable.parent.path,
      'Resources',
      'python',
      'bin',
      'python3.13',
    );
    return LocalWorker(
      script,
      onProgress: progress ? _setStage : null,
      python: Platform.isMacOS
          ? (File(macPython).existsSync() ? macPython : '/usr/bin/python3')
          : (Platform.isWindows
                ? (File(embedded).existsSync() ? embedded : 'python')
                : 'python3'),
    );
  }

  void _setStage(Capture capture, String state) {
    if (_closed || _progress[capture.id] == state) return;
    _progress[capture.id] = state;
    _load();
  }

  Future<void> _process() async {
    if (preview || _closed || !library.desktop || _draining) return;
    // A reconnect can deliver a burst of links. Keep a single FIFO consumer,
    // while the receiver continues to acknowledge each durable insert.
    _draining = true;
    try {
      final run = _processor ?? _worker(progress: true).call;
      while (!_closed) {
        String? active;
        final didWork = await library.processNext((entry) async {
          active = entry.id;
          _setStage(entry, '正在读取作品信息');
          return run(entry);
        });
        _progress.remove(active);
        if (!didWork) break;
        unawaited(_analyze());
        _load();
      }
    } finally {
      _draining = false;
    }
    unawaited(_analyze());
  }

  Future<String?> pickImage({required String folder}) async {
    final bytes = await native.invokeMethod<Uint8List>('pickImage');
    if (bytes == null) return null;
    return library.storeImage(bytes, folder: folder);
  }

  File? imageFile(String relative) => library.imageFile(relative);

  Future<void> enrich(Entry e) async {
    final doc = library.get(e.id);
    if (!library.desktop ||
        doc == null ||
        doc.revision != e.revision ||
        e.pending) {
      throw StateError('请刷新后在电脑上打开已保存的文案。');
    }
    final result = await _worker().enrich(doc);
    if (_closed) return;
    library.fillMissing(doc, result);
    _load();
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(_shortcutVerified.close());
    _connection?.cancel();
    if (!preview &&
        (Platform.isIOS || Platform.isMacOS || Platform.isWindows)) {
      native.setMethodCallHandler(null);
    }
    WidgetsBinding.instance.removeObserver(this);
    for (final t in _timers) {
      t.cancel();
    }
    _server?.close();
    if (library.desktop) iphone.dispose();
    if (library.desktop) unawaited(browser.close());
    super.dispose();
  }

  void toggleFavorite(Entry e) {
    library.setStar(e.id, !e.favorite);
    _load();
  }

  Future<String> save(String title, String body, {Entry? original}) async {
    final id = original == null
        ? library.create(title, body)
        : library.edit(original.id, original.revision, title, body).id;
    _load();
    if (!library.desktop) unawaited(syncNow());
    return id;
  }

  Future<String> capture(String text, String note) async {
    final c = Capture.fromShare(text, note: note);
    library.enqueue(c);
    _load();
    if (library.desktop) {
      unawaited(_process());
    } else {
      unawaited(syncNow());
    }
    return c.id;
  }

  /// Mac / Windows global shortcut. Returns the same short status the phone shows.
  /// A link already waiting is not queued twice.
  Future<String> captureFromHotkey(String text) async {
    final Capture c;
    try {
      c = Capture.fromShare(text);
    } on FormatException catch (e) {
      return e.message.replaceAll('。', '');
    }
    final waiting = library.pending.any((row) {
      try {
        return Capture.fromJson(jsonDecode(row['payload'] as String)).key ==
            c.key;
      } catch (_) {
        return false;
      }
    });
    if (!waiting) {
      library.enqueue(c);
      _load();
      unawaited(_process());
    }
    final busy = _progress.isNotEmpty;
    return busy ? '已入库，正在排队' : '已入库，正在转写';
  }

  Future<void> retry(Entry e) async {
    if (!e.canRetry || _progress.containsKey(e.id)) return;
    library.retry(e.id);
    _load();
    if (library.desktop) {
      unawaited(_process());
    } else {
      await syncNow();
    }
  }

  Future<void> showFile(Entry e) async {
    final d = library.get(e.id);
    if (d == null) throw StateError('请刷新文案库');
    if (Platform.isMacOS) {
      await Process.run('/usr/bin/open', ['-R', d.path]);
    } else if (Platform.isWindows) {
      await Process.run('explorer.exe', ['/select,', d.path]);
    }
  }

  Future<void> openDesktopUrl(Uri url) async {
    final result = await Process.run(
      Platform.isMacOS
          ? '/usr/bin/open'
          : Platform.isWindows
          ? 'explorer.exe'
          : 'xdg-open',
      [url.toString()],
    );
    if (result.exitCode != 0 && !Platform.isWindows)
      throw const FormatException('无法打开链接，请检查默认浏览器。');
  }

  Future<void> openSource(Entry e) async {
    final u = Uri.tryParse(e.url);
    if (u == null || u.scheme != 'https' || u.host.isEmpty)
      throw const FormatException('没有可打开的原始链接。');
    if (library.desktop) {
      await openDesktopUrl(u);
    } else {
      await native.invokeMethod('openUrl', u.toString());
    }
  }

  bool _analyzing = false;

  void changed({bool sync = true}) {
    if (_closed) return;
    _load();
    if (sync && !library.desktop) unawaited(syncNow());
    if (library.desktop) unawaited(_analyze());
  }

  void request(Iterable<String> ids, String kind) {
    for (final id in ids) {
      final doc = library.get(id);
      if (doc == null || (kind == 'visual' && doc.field('来源').isEmpty))
        continue;
      library.requestAnalysis(id, kind);
    }
    changed();
  }

  Future<void> _analyze() async {
    if (preview || _analyzing || _closed || !library.desktop) return;
    _analyzing = true;
    try {
      while (!_closed) {
        final task = library.claimAnalysis();
        if (task == null) break;
        final String id = task['id'], kind = task['kind'];
        _load();
        String problem = '';
        bool current() =>
            !_closed && library.analysis(id, kind)?['token'] == task['token'];
        try {
          final doc = library.get(id);
          if (doc == null) throw StateError('文案尚未同步完成，请稍后重试。');
          final result = await _worker().analyze(doc, kind);
          if (current()) library.applyAnalysis(doc, kind, result);
        } on StateError catch (e) {
          problem = e.message;
        } on FormatException catch (e) {
          problem = e.message;
        } catch (_) {
          problem = '电脑未能完成整理，请检查本地模型或稍后重试。';
        }
        if (current()) library.finishAnalysis(task, error: problem);
        _load();
      }
    } finally {
      _analyzing = false;
    }
  }

  Entry saveInline(Entry original, String title, String markdown) {
    final fresh = Entry.doc(
      library.edit(original.id, original.revision, title, markdown),
    );
    if (fresh.folder != '冲突备份' &&
        fresh.url.isNotEmpty &&
        fresh.note != original.note &&
        requestsVisual(fresh.note) &&
        !fresh.markdown.contains('\n## ${NoteFormat.name('visual')}\n')) {
      library.requestAnalysis(fresh.id, 'visual', force: true);
    }
    scheduleMicrotask(() => changed());
    return fresh;
  }

  // Choose the folder once, after importing any captures waiting on disk.
  bool _startInGuide = false;
  bool takeGuideStart() {
    if (!_startInGuide) return false;
    _startInGuide = false;
    return items.every(isGuideCopy);
  }

  void seedExamples() => installGuide(restore: true);

  void installGuide({bool restore = false}) {
    if (!library.hasSetting('guide.v2') &&
        !library.hasSetting('welcome.v2') &&
        items.isEmpty) {
      _startInGuide = true;
    }
    final upgrade = !restore && library.hasSetting('guide.v2');
    const shortcutGuide = 'guide.platform.v5';
    if (upgrade && library.hasSetting(shortcutGuide)) return;
    if (upgrade && !library.folderPaths.contains('使用指南')) return;
    if (!library.folderPaths.contains('使用指南')) library.createFolder('使用指南');
    var migrated = true;
    for (final page in guidePages.entries.toList().reversed) {
      final (title, contents) = page.value;
      final body = '---\n使用指南: "${page.key}"\n---\n\n${contents.trim()}\n';
      if (upgrade) {
        try {
          library.refreshGuide('guide-${page.key}', title, body);
        } on FileSystemException {
          migrated = false; // Retry locked guides on the next launch.
          continue;
        }
        continue;
      }
      library.create(title, body, folder: '使用指南', seedKey: 'guide-${page.key}');
    }
    library.setSetting('guide.v2', '1');
    if (migrated) library.setSetting(shortcutGuide, '1');
    _load();
  }

  Future<void> tour(BuildContext context) async {
    await showDialog<void>(context: context, builder: (_) => _Welcome(this));
    if (!_closed) library.setSetting('welcome.v2', '1');
  }

  Future<void> rules(BuildContext context) =>
      showDialog<void>(context: context, builder: (_) => _FilingRules(this));

  void settings(BuildContext context, {bool browserSetup = false}) =>
      showDialog<void>(
        context: context,
        useSafeArea: library.desktop,
        builder: (_) => library.desktop
            ? _DesktopSettings(this, browserSetup: browserSetup)
            : _Settings(this),
      );
}
