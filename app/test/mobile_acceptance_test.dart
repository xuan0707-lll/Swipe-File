import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_core/update.dart';
import 'package:inspiration_next/capture_shortcut.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

const _output = String.fromEnvironment('SCREEN_DIR');
const _fontFile = String.fromEnvironment('SCREEN_FONT_FILE');
const _font = String.fromEnvironment('SCREEN_FONT', defaultValue: 'PingFang');
const _canvasKey = ValueKey('library-preview');
Future<void> _loadFonts() async {
  if (_output.isEmpty) return;
  if (_fontFile.isEmpty || !File(_fontFile).existsSync()) {
    throw ArgumentError('导出截图前须指定支持中文的 SCREEN_FONT_FILE');
  }
  final bytes = ByteData.sublistView(File(_fontFile).readAsBytesSync());
  await (FontLoader(_font)..addFont(Future.value(bytes))).load();
  final families =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final item in families) {
    final loader = FontLoader(item['family'] as String);
    for (final row in item['fonts'] as List) {
      loader.addFont(rootBundle.load(row['asset'] as String));
    }
    await loader.load();
  }
}

Future<void> _snapshot(WidgetTester tester, String basename) async {
  if (_output.isEmpty) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_canvasKey),
    );
    final screenshot = await boundary.toImage(
      pixelRatio: boundary.size.width > 800 ? 1.25 : 2,
    );
    final data = await screenshot.toByteData(format: ui.ImageByteFormat.png);
    screenshot.dispose();
    Directory(_output).createSync(recursive: true);
    File(
      '$_output/$basename.png',
    ).writeAsBytesSync(data!.buffer.asUint8List(), flush: true);
  });
  expect(tester.takeException(), isNull);
}

String _nextVersion() {
  final parts = appVersion.split('.').map(int.parse).toList();
  parts[2]++;
  return parts.join('.');
}

// This uses PhoneStartup (preview is off) and a disposable library. The only
// external boundaries replaced are the version server, pairing and iOS.
class _Release extends UpdateChecker {
  _Release(Directory root, String platform, DateTime Function() clock)
    : super(
        currentVersion: appVersion,
        platform: platform,
        stateFile: File('${root.path}/version.json'),
        clock: clock,
      );
  int requests = 0;
  bool offline = false;
  @override
  Future<UpdateOffer?> checkAutomatically() async {
    requests++;
    if (offline) return null;
    final android = platform == 'android';
    final item = UpdateOffer(
      version: _nextVersion(),
      platform: platform,
      notes: '手机引导和收藏说明已更新，可在“关于”中查看制作者的全部仓库。',
      page: Uri.parse('https://example.org/release'),
      download: android ? Uri.parse('https://example.org/update.apk') : null,
      sha256: android ? 'a' * 64 : null,
    );
    stateFile.writeAsStringSync(jsonEncode({'offer': item.toJson()}));
    return item;
  }
}

class _NoDownload extends CaptureShortcut {
  _NoDownload(Directory d) : super(d, native, (_) async => {});
  @override
  Future<Uint8List> prepare() async => Uint8List(128);
}

class _PairedPhone extends LibraryModel {
  _PairedPhone(super.library, UpdateChecker checker)
    : super(updateChecker: checker);
  @override
  bool get paired => true;
  @override
  late final CaptureShortcut captureShortcut = _NoDownload(library.root);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  _manifestStartupTests();
  _installedReleaseTests();
  for (final os in [TargetPlatform.android, TargetPlatform.iOS]) {
    final ios = os == TargetPlatform.iOS;
    final name = ios ? 'iphone' : 'android';
    testWidgets('真实启动入口完成配对恢复后自动提示，稍后提醒跨重启生效，次日恢复 $os', (t) async {
      final root = Directory.systemTemp.createTempSync('mobile-contract-');
      final db = Library.open(root, desktop: false);
      final calls = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(native, (c) async {
        calls.add(c.method);
        return switch (c.method) {
          'captureShortcutReady' => false,
          'captureSoundEnabled' => true,
          'captureFailureAlertStatus' => 'ask',
          'openCaptureShortcut' => 'opened',
          _ => null,
        };
      });
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      debugDefaultTargetPlatformOverride = os;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      var now = DateTime(2026, 12, 20, 23, 55);
      final service = _Release(root, ios ? 'ios' : 'android', () => now);
      _PairedPhone? model;
      addTearDown(() {
        messenger.setMockMethodCallHandler(native, null);
        model?.dispose();
        db.close();
        root.deleteSync(recursive: true);
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
        debugDefaultTargetPlatformOverride = null;
      });
      Future<void> launch() async {
        await t.pumpWidget(const SizedBox());
        model?.dispose();
        final fresh = model = _PairedPhone(db, service);
        await t.pumpWidget(
          RepaintBoundary(
            key: _canvasKey,
            child: InboxApp(model: fresh),
          ),
        );
        await fresh.start();
        await t.pumpAndSettle();
        if (_output.isNotEmpty) {
          await t.runAsync(
            () => precacheImage(
              const AssetImage('assets/icon.png'),
              t.element(find.byType(Scaffold).first),
            ),
          );
          await t.pumpAndSettle();
        }
      }

      Future<void> tap(String label) async {
        final f = find.text(label).last;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await launch();
      expect(find.text('欢迎使用灵感库'), findsOneWidget);
      expect(find.text('本次更新'), findsNothing);
      expect(db.setting('update.seenVersion'), appVersion);
      expect(service.requests, 0);
      if (ios) {
        await tap('下一步');
        await tap('下一步');
        expect(find.text('未配对'), findsNothing);
        await _snapshot(t, 'iphone-add');
        await tap('添加后台收藏快捷指令');
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          t.binding.handleAppLifecycleStateChanged(state);
        }
        await t.pumpAndSettle();
        expect(find.text('开始收藏'), findsOneWidget);
        await _snapshot(t, 'iphone-back');
        expect(service.requests, 0);
        await tap('进入灵感库');
        expect(find.text('发现新版本'), findsNothing, reason: '首次使用指南处于前台，暂缓提示');
      }
      await t.pumpWidget(const SizedBox());
      model?.dispose();
      model = null;
      db.setSetting('phone.setup.v1', '1');
      db.setSetting('welcome.v2', '1');
      db.create('视频收藏笔记', '本机测试文案');
      final before = service.requests;
      await launch();
      expect(service.requests, before + 1);
      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);
      expect(find.text('稍后提醒'), findsOneWidget);
      await _snapshot(t, '$name-auto');
      await tap('稍后提醒');
      expect(find.bySemanticsLabel('设置，有新版本'), findsOneWidget);
      await _snapshot(t, '$name-later');
      await launch();
      expect(find.text('发现新版本'), findsOneWidget, reason: '未更新前每次重开应用继续提醒');
      await tap('稍后提醒');
      service.offline = true;
      now = now.add(const Duration(minutes: 10));
      await launch();
      expect(find.text('发现新版本'), findsNothing, reason: '离线不能拿旧记录打断用户');
      expect(
        find.bySemanticsLabel('设置，有新版本'),
        findsOneWidget,
        reason: '已发现的新版离线仍保留红点',
      );
      service.offline = false;
      await launch();
      expect(find.text('发现新版本'), findsOneWidget);
      expect(calls, isNot(contains('installUpdate')));
      expect(calls, isNot(contains('beginCaptureShortcutCheck')));
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }
}

// Use a real HTTP response and the production persistent checker. Only switch
// the test binding's HTTP transport back to Dart's for this loopback request.
class _Loopback extends HttpOverrides {}

class _ManifestChecker extends UpdateChecker {
  _ManifestChecker(this.tester, Directory root, int port)
    : super(
        currentVersion: appVersion,
        platform: 'android',
        clock: () => DateTime(2026, 12, 20, 17),
        stateFile: File('${root.path}/update.json'),
        manifest: Uri.parse('http://127.0.0.1:$port/latest.json'),
      );

  final WidgetTester tester;
  late final Future<UpdateOffer?> request;
  @override
  Future<UpdateOffer?> checkAutomatically() =>
      request = tester.runAsync<UpdateOffer?>(
        () => HttpOverrides.runWithHttpOverrides(
          super.checkAutomatically,
          _Loopback(),
        ),
      );
}

void _manifestStartupTests() {
  for (final previous in [false, true]) {
    testWidgets(
      previous ? '安卓发版前查过无新版，发布后同日打开文案库会重新查询并弹窗' : '安卓无检查记录时，打开文案库自动查询并弹窗',
      (t) async {
        final root = Directory.systemTemp.createTempSync('android-manifest-');
        final db = Library.open(root, desktop: false);
        db.setSetting('phone.setup.v1', '1');
        db.setSetting('welcome.v2', '1');
        db.setSetting('update.seenVersion', appVersion);
        db.create('视频收藏笔记', '本机测试文案');
        final messenger = t.binding.defaultBinaryMessenger;
        final calls = <String>[];
        messenger.setMockMethodCallHandler(native, (call) async {
          calls.add(call.method);
          return null;
        });
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        final next = _nextVersion();
        final body = jsonEncode({
          'version': next,
          'notes': '同日发布的更新',
          'assets': {
            'android': {
              'url': 'https://example.org/update.apk',
              'sha256': 'b' * 64,
            },
          },
        });
        var hits = 0;
        final server = (await t.runAsync(() async {
          final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          http.listen((req) async {
            if (req.uri.path == '/latest.json') hits++;
            req.response.headers.contentType = ContentType.json;
            req.response.write(body);
            await req.response.close();
          });
          return http;
        }))!;
        final checker = _ManifestChecker(t, root, server.port);
        if (previous) {
          checker.stateFile.writeAsStringSync(
            jsonEncode({
              'checked': checker
                  .clock()
                  .toUtc()
                  .subtract(const Duration(hours: 2))
                  .toIso8601String(),
              'offer': null,
            }),
          );
        }
        final model = _PairedPhone(db, checker);
        addTearDown(() async {
          messenger.setMockMethodCallHandler(native, null);
          debugDefaultTargetPlatformOverride = null;
          t.view.resetDevicePixelRatio();
          t.view.resetPhysicalSize();
          model.dispose();
          db.close();
          await server.close(force: true);
          root.deleteSync(recursive: true);
        });
        await t.pumpWidget(InboxApp(model: model));
        await model.start();
        await t.pumpAndSettle();
        // Await the I/O already started by the first frame. Never trigger a
        // manual check or call autoCheck from the test.
        await checker.request;
        await t.pumpAndSettle();
        final shown = find.text('发现新版本');
        expect(hits, 1, reason: '主界面必须重新读取版本文件');
        expect(shown, findsOneWidget);
        expect(find.textContaining('灵感库 $next'), findsOneWidget);
        expect(find.text('检查更新'), findsNothing);
        expect(find.text('立即更新'), findsOneWidget);
        expect(find.text('稍后提醒'), findsOneWidget);
        expect(calls, isNot(contains('installUpdate')));
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}

void _installedReleaseTests() {
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    final desktop =
        platform == TargetPlatform.macOS || platform == TargetPlatform.windows;
    final name = platform == TargetPlatform.iOS
        ? 'iphone'
        : platform.name.toLowerCase();
    testWidgets('更新完成后从离线首页查看本版变化，关闭后不重复 $name', (t) async {
      final root = Directory.systemTemp.createTempSync('installed-release-');
      final db = Library.open(root, desktop: desktop);
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(native, (_) async => null);
      debugDefaultTargetPlatformOverride = platform;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = desktop
          ? const Size(1200, 760)
          : const Size(390, 844);
      final checker = _Release(root, name, DateTime.now)..offline = true;
      LibraryModel? model;
      addTearDown(() {
        model?.dispose();
        messenger.setMockMethodCallHandler(native, null);
        db.close();
        root.deleteSync(recursive: true);
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
        debugDefaultTargetPlatformOverride = null;
      });
      Future<void> launch() async {
        await t.pumpWidget(const SizedBox());
        model?.dispose();
        final next = model = desktop
            ? LibraryModel(db, updateChecker: checker)
            : _PairedPhone(db, checker);
        await t.pumpWidget(
          RepaintBoundary(
            key: _canvasKey,
            child: InboxApp(model: next),
          ),
        );
        if (!desktop) await next.start();
        await t.pumpAndSettle();
      }

      db.setSetting('guide.v2', '1');
      if (!desktop) {
        db.setSetting('phone.setup.v1', '1');
      }
      db.setSetting('welcome.v2', '1');
      db.setSetting(
        'update.lastPrompt',
        DateTime.now().toUtc().toIso8601String(),
      );
      if (platform == TargetPlatform.iOS ||
          platform == TargetPlatform.windows) {
        db.setSetting('update.seenVersion', '0.4.8');
      }
      db.create(
        '未命名',
        '---\n平台: "抖音"\n标题来源: "待概括"\n作者: "测试作者"\n---\n\n## 发布文案\n\n在家录制vlog怎么布光 #拍摄 #vlog#布光#镜头\n\n## 视频文案转写\n\n测试正文。',
      );
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await launch();
      expect(find.text('本次更新'), findsNothing);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('本次更新'), findsOneWidget);
      expect(find.text('灵感库 $appVersion'), findsOneWidget);
      expect(find.text('新增功能'), findsOneWidget);
      expect(find.text('问题修复'), findsOneWidget);
      final (feature, fix) = switch (platform) {
        TargetPlatform.windows => ('自动重连并尝试续传', '误开文档目录'),
        TargetPlatform.macOS => ('直接复制反馈链接', '部分中文标点和乱码'),
        _ => ('复制完整链接', '转写组件缺失时会提示在电脑上的安装位置'),
      };
      expect(find.textContaining(feature), findsOneWidget);
      expect(find.text('发现新版本'), findsNothing);
      expect(find.textContaining(fix), findsOneWidget);
      expect(db.setting('update.seenVersion'), isNot(appVersion));
      if (_output.isNotEmpty) {
        await t.runAsync(
          () => precacheImage(
            const AssetImage('assets/icon.png'),
            t.element(find.text('本次更新')),
          ),
        );
        await t.pumpAndSettle();
      }
      await _snapshot(t, '$name-whats-new');
      await t.ensureVisible(find.text('知道了'));
      await t.tap(find.text('知道了'));
      await t.pumpAndSettle();
      expect(db.setting('update.seenVersion'), appVersion);
      expect(find.text('本次更新'), findsNothing);
      expect(find.text('在家录制vlog怎么布光'), findsWidgets);
      await _snapshot(t, '$name-caption-title');
      await launch();
      expect(find.text('本次更新'), findsNothing, reason: '同一版本已读');
      db.setSetting('update.seenVersion', '99.0.0');
      await launch();
      expect(find.text('本次更新'), findsNothing, reason: '降级不当作升级');
      await t.pumpWidget(const SizedBox());
    });
  }
  testWidgets('全新安装和首次引导完成后重开都不显示更新成功', (t) async {
    final root = Directory.systemTemp.createTempSync('new-install-');
    final db = Library.open(root, desktop: true);
    final c = _Release(root, 'macos', DateTime.now)..offline = true;
    final first = LibraryModel(db, updateChecker: c);
    first.installGuide();
    await t.pumpWidget(InboxApp(model: first));
    await t.pumpAndSettle();
    expect(find.text('本次更新'), findsNothing);
    await t.pumpWidget(const SizedBox());
    first.dispose();
    db.setSetting('welcome.v2', '1');
    final second = LibraryModel(db, updateChecker: c);
    addTearDown(() {
      second.dispose();
      db.close();
      root.deleteSync(recursive: true);
    });
    await t.pumpWidget(InboxApp(model: second));
    await t.pumpAndSettle();
    expect(find.text('本次更新'), findsNothing);
    expect(db.setting('update.seenVersion'), appVersion);
    await t.pumpWidget(const SizedBox());
  });
}
