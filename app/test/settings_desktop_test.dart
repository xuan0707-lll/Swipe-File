import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';
import 'package:path/path.dart' as p;

const _categories = [
  '设备连接',
  '浏览器扩展',
  '通用',
  '本地模型',
  '文案管理',
  '画面识别',
  '连接我的 AI',
  '使用引导',
  '关于',
];
const _content = ValueKey('设置内容');
const _canvas = ValueKey('桌面设置预览');
const _window = ValueKey('设置窗口');
const _recorder = ValueKey('快捷键录制');

// The Mac model panel keeps a progress bar running; pump a bounded time.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _category(String name) => find.descendant(
  of: find.byKey(const ValueKey('设置分类')),
  matching: find.text(name),
);

class _Native {
  final calls = <MethodCall>[];
  var enabled = true;
  bool? sound;
  Map<String, Object?> combo;
  final Map<String, Object?> fallback;
  final Set<String> taken;
  _Native(this.combo, {this.taken = const {}}) : fallback = combo;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'hotkeyStatus':
        return {'enabled': enabled, 'combo': combo, 'defaultCombo': fallback};
      case 'setHotkey':
        final args = Map<String, Object?>.from(call.arguments as Map);
        if (args['enabled'] == false) {
          enabled = false;
          return {'ok': true};
        }
        final next = Map<String, Object?>.from(args['combo'] as Map);
        if (taken.contains(next['label']))
          return {'ok': false, 'reason': 'taken'};
        combo = next;
        enabled = true;
        return {'ok': true};
      case 'captureSoundEnabled':
        return sound;
      case 'setCaptureSound':
        return sound = call.arguments as bool;
    }
    return null;
  }

  List<Map> get sets => [
    for (final c in calls)
      if (c.method == 'setHotkey') c.arguments as Map,
  ];
}

Future<LibraryModel> _open(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.macOS,
  _Native? hotkey,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1230, 800);
  final root = Directory.systemTemp.createTempSync('inbox-settings-');
  final library = Library.open(root, desktop: true);
  final model = LibraryModel(library, preview: true);
  final messenger = tester.binding.defaultBinaryMessenger;
  if (hotkey != null) messenger.setMockMethodCallHandler(native, hotkey.handle);
  addTearDown(() {
    messenger.setMockMethodCallHandler(native, null);
    debugDefaultTargetPlatformOverride = null;
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  model.seedExamples();
  await tester.pumpWidget(
    RepaintBoundary(
      key: _canvas,
      child: InboxApp(model: model),
    ),
  );
  await tester.pumpAndSettle();
  return model;
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('设置'));
  await _settle(tester);
}

Future<void> _record(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
  await tester.tap(find.byKey(_recorder));
  await tester.pump();
  for (final k in keys) {
    await tester.sendKeyDownEvent(k);
  }
  for (final k in keys.reversed) {
    await tester.sendKeyUpEvent(k);
  }
  await _settle(tester);
}

String _label(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(of: find.byKey(_recorder), matching: find.byType(Text)),
    )
    .map((t) => t.data)
    .join();

void main() {
  const feedbackUrl =
      'https://github.com/xuan0707-lll/Swipe-File/issues/new?template=feedback.yml&version=$appVersion&platform=Windows';
  testWidgets('Windows 关于页将完整地址交给浏览器，保留反馈模板、版本和平台', (tester) async {
    await _open(tester, platform: TargetPlatform.windows);
    final opened = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(native, (
      call,
    ) async {
      if (call.method != 'openUrl') return null;
      opened.add(call.arguments as String);
      return true;
    });
    await _openSettings(tester);
    await tester.tap(_category('关于'));
    await _settle(tester);
    for (final label in ['用户反馈', '项目仓库', '我萱布']) {
      await tester.tap(find.text(label));
      await _settle(tester);
      expect(find.text('请在浏览器中打开'), findsNothing);
    }
    expect(opened, [
      feedbackUrl,
      'https://github.com/xuan0707-lll/Swipe-File',
      'https://github.com/xuan0707-lll',
    ]);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final outcome in ['rejected', 'missing', 'error']) {
    testWidgets('Windows 反馈打开失败时可复制完整链接 $outcome', (tester) async {
      await _open(tester, platform: TargetPlatform.windows);
      final messenger = tester.binding.defaultBinaryMessenger;
      String? copied;
      messenger.setMockMethodCallHandler(native, (call) async {
        if (call.method != 'openUrl') return null;
        if (outcome == 'error') throw PlatformException(code: 'no_browser');
        return outcome == 'rejected' ? false : null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _openSettings(tester);
      await tester.tap(_category('关于'));
      await _settle(tester);
      await tester.tap(find.text('用户反馈'));
      await _settle(tester);
      expect(find.text('请在浏览器中打开'), findsOneWidget);
      expect(find.text(feedbackUrl), findsOneWidget);
      expect(copied, isNull);
      await tester.tap(find.text('复制链接'));
      await _settle(tester);
      expect(copied, feedbackUrl);
      expect(find.text('请在浏览器中打开'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets('关于页显示作者主页、项目仓库，协议仅留在 GitHub $platform', (tester) async {
      await _open(tester, platform: platform);
      await _openSettings(tester);
      await tester.tap(_category('关于'));
      await _settle(tester);
      for (final text in ['灵感库', 'Swipe File', '制作者', '我萱布', '项目仓库', '用户反馈']) {
        expect(
          find.descendant(of: find.byKey(_content), matching: find.text(text)),
          findsOneWidget,
        );
      }
      expect(find.bySemanticsLabel('我萱布的 GitHub 个人主页'), findsOneWidget);
      expect(find.text('GPL-3.0'), findsNothing);
      expect(find.text('开源协议'), findsNothing);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
  test('扩展复制到独立的稳定目录，只更新受管理且未改动的文件', () {
    final temp = Directory.systemTemp.createTempSync('inbox-extension-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final source = Directory(p.join(temp.path, 'bundle'))..createSync();
    final root = Directory(p.join(temp.path, 'library'))..createSync();
    const files = [
      'manifest.json',
      'icon.png',
      'page.js',
      'bridge.js',
      'background.js',
      'popup.css',
      'popup.html',
      'popup.js',
    ];
    for (final name in [...files, 'private.txt']) {
      File(p.join(source.path, name)).writeAsStringSync('v1');
    }
    final folder = prepareBrowserExtension(root, source);
    expect(folder.path, p.join(root.path, '浏览器', '灵感库网页扩展'));
    expect(
      folder.listSync().map((f) => p.basename(f.path)),
      unorderedEquals(files),
    );
    final meta = Directory(p.join(folder.path, '_metadata'))..createSync();
    File(p.join(source.path, 'page.js')).writeAsStringSync('v2');
    expect(prepareBrowserExtension(root, source).path, folder.path);
    expect(meta.existsSync(), isTrue);
    // A previous rollout was interrupted after moving just page.js.
    final record = File(p.join(folder.parent.path, '.inspiration-extension'));
    final journal = File('${record.path}.pending');
    final earlier = record.readAsLinesSync();
    File(p.join(source.path, 'page.js')).writeAsStringSync('interrupted');
    prepareBrowserExtension(root, source);
    record.copySync(journal.path);
    record.writeAsStringSync(earlier.join('\n'));
    File(p.join(source.path, 'page.js')).writeAsStringSync('v2');
    prepareBrowserExtension(root, source);
    expect(journal.existsSync(), isFalse);
    expect(File(p.join(folder.path, 'page.js')).readAsStringSync(), 'v2');
    final legacy = folder.renameSync(p.join(folder.parent.path, '灵感入库网页扩展'));
    File(p.join(source.path, 'manifest.json')).writeAsStringSync('v3');
    expect(prepareBrowserExtension(root, source).path, legacy.path);
    expect(File(p.join(legacy.path, 'manifest.json')).readAsStringSync(), 'v3');
    expect(Directory(p.join(legacy.path, '_metadata')).existsSync(), isTrue);
    folder.createSync();
    expect(() => prepareBrowserExtension(root, source), throwsStateError);
    legacy.deleteSync(recursive: true);
    folder.deleteSync(recursive: true);
    expect(prepareBrowserExtension(root, source).path, folder.path);
    final page = File(p.join(folder.path, 'page.js'));
    expect(page.readAsStringSync(), 'v2');
    page.writeAsStringSync('用户修改');
    expect(() => prepareBrowserExtension(root, source), throwsStateError);
    expect(page.readAsStringSync(), '用户修改');
    if (!Platform.isWindows) {
      final other = Directory(p.join(temp.path, 'other'))..createSync();
      Link(p.join(other.path, '浏览器')).createSync(source.path);
      expect(() => prepareBrowserExtension(other, source), throwsStateError);
      expect(source.listSync(), hasLength(files.length + 1));
    }
  });

  testWidgets('桌面添加菜单直达扩展设置，查看说明不会自动开启配对', (tester) async {
    final model = await _open(tester, platform: TargetPlatform.windows);
    await tester.tap(find.byTooltip('添加'));
    await _settle(tester);
    await tester.tap(find.text('导入历史收藏'));
    await _settle(tester);
    expect(find.text('连接浏览器'), findsOneWidget);
    expect(find.text('显示扩展文件夹'), findsOneWidget);
    expect(find.textContaining('Ctrl + Shift + Y'), findsOneWidget);
    expect(find.textContaining('无需复制链接'), findsOneWidget);
    expect(find.text('生成配对码'), findsNothing);
    expect(model.browser.running, isFalse);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Mac 顶部三栏对齐，只留出系统标题栏和窗口按钮的高度', (tester) async {
    await _open(tester);
    final copy = tester.getRect(find.widgetWithText(FilledButton, '复制文案'));
    expect(copy.top, inInclusiveRange(30, 35));
    for (final target in [
      find.text('灵感库'),
      find.descendant(
        of: find.byKey(const ValueKey('文案列表')),
        matching: find.text('使用指南'),
      ),
      find.byTooltip('添加'),
      find.byTooltip('上一篇'),
    ]) {
      expect(tester.getCenter(target).dy, closeTo(copy.center.dy, 1));
    }
    await tester.tap(find.byTooltip('添加'));
    await _settle(tester);
    expect(find.text('新建文案'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('设置分类与内容共用四个圆角，底色不会越过窗口边缘', (tester) async {
    await _open(tester);
    await _openSettings(tester);
    await tester.tap(_category('连接我的 AI'));
    await _settle(tester);
    final left = tester.getRect(find.byKey(const ValueKey('设置分类')));
    // Check what is actually painted. An unclipped sidebar can cover a corner
    // even when the dialog background itself is rounded.
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_canvas),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      int red(double x, double y) =>
          pixels!.getUint8((image.width * y.floor() + x.floor()) * 4);
      final rightEdge = image.width - left.left;
      for (final y in [left.top + 2, left.bottom - 3]) {
        expect(red(left.left + 2, y), lessThan(200));
        expect(red(rightEdge - 3, y), lessThan(200));
        expect(red(left.left + 40, y), greaterThan(225));
        expect(red(rightEdge - 40, y), greaterThan(225));
      }
      image.dispose();
    });
    debugDefaultTargetPlatformOverride = null;
    expect(tester.takeException(), isNull);
  });

  testWidgets('左下角只有齿轮可点，同步状态是纯文字', (tester) async {
    final model = await _open(tester);
    await tester.tap(find.text(model.deviceStatus), warnIfMissed: false);
    await _settle(tester);
    expect(find.byKey(_window), findsNothing);
    await _openSettings(tester);
    expect(find.byKey(_window), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('默认打开设备连接，9 个分类可切换，每页不滚动且不超出窗口', (tester) async {
    await _open(tester, hotkey: _Native(_mac('⌃⌥V', 9, ['ctrl', 'alt'])));
    await _openSettings(tester);
    for (final name in _categories) {
      expect(_category(name), findsOneWidget, reason: name);
    }
    expect(find.text('生成配对码'), findsOneWidget);
    final window = tester.getRect(find.byKey(_window));
    expect(window.width, greaterThan(window.height));
    for (final name in _categories) {
      await tester.tap(_category(name));
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: name);
      if (name == '浏览器扩展') {
        expect(find.text('连接 Chrome'), findsOneWidget);
        expect(find.text('显示扩展文件夹'), findsOneWidget);
        expect(find.textContaining('Control + Shift + Y'), findsOneWidget);
        expect(find.textContaining('无需复制链接'), findsOneWidget);
        expect(find.textContaining('导入历史收藏'), findsOneWidget);
        expect(find.text('复制连接码'), findsOneWidget);
      }
      expect(
        find.descendant(
          of: find.byKey(_content),
          matching: find.byType(Scrollable),
        ),
        findsNothing,
        reason: name,
      );
      final page = tester.getRect(find.byKey(_content));
      expect(page.bottom, lessThanOrEqualTo(window.bottom), reason: name);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('连接我的 AI：显示文案库路径，复制的提示词含实际路径', (tester) async {
    final model = await _open(tester);
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _openSettings(tester);
    await tester.tap(_category('连接我的 AI'));
    await _settle(tester);
    final path = model.library.documents.path;
    expect(find.text(path), findsOneWidget);
    // The button names the file manager of the computer running the app.
    expect(
      find.text(Platform.isWindows ? '在资源管理器中打开' : '在访达中打开'),
      findsOneWidget,
    );
    await tester.tap(find.text('复制连接提示词'));
    await _settle(tester);
    expect(copied, contains(path));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Mac 录键：Esc 取消不改；被占用时保留原组合并提示；可恢复默认和关闭', (tester) async {
    final hotkey = _Native(_mac('⌃⌥V', 9, ['ctrl', 'alt']), taken: {'⌃⌥K'});
    await _open(tester, hotkey: hotkey);
    await _openSettings(tester);
    await tester.tap(_category('通用'));
    await _settle(tester);
    expect(_label(tester), '⌃⌥V');
    expect(find.textContaining('Control + Shift + Y'), findsOneWidget);
    expect(find.textContaining('全局快捷键读取剪贴板'), findsOneWidget);

    await tester.tap(find.byKey(_recorder));
    await tester.pump();
    expect(find.textContaining('按下新的组合键'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(hotkey.sets, isEmpty);
    expect(_label(tester), '⌃⌥V');

    await _record(tester, [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.keyK,
    ]);
    expect(hotkey.sets.single['combo'], {
      'keyCode': 40, // kVK_ANSI_K
      'modifiers': ['ctrl', 'alt'],
      'label': '⌃⌥K',
    });
    expect(_label(tester), '⌃⌥V');
    expect(find.textContaining('⌃⌥K 已被其他程序占用'), findsOneWidget);

    await _record(tester, [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.keyJ,
    ]);
    expect(hotkey.sets.last['combo'], {
      'keyCode': 38, // kVK_ANSI_J
      'modifiers': ['ctrl', 'alt', 'shift'],
      'label': '⌃⌥⇧J',
    });
    expect(_label(tester), '⌃⌥⇧J');

    await tester.tap(find.text('恢复默认'));
    await _settle(tester);
    expect(hotkey.sets.last['combo'], hotkey.fallback);
    expect(_label(tester), '⌃⌥V');

    await tester.tap(find.byKey(const ValueKey('快捷键开关')));
    await _settle(tester);
    expect(hotkey.sets.last, {'enabled': false});
    expect(hotkey.enabled, isFalse);
    expect(find.text('已关闭全局快捷键'), findsOneWidget);
    expect(find.textContaining('Control + Shift + Y'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('单独的字母键不算组合键，不发给系统', (tester) async {
    final hotkey = _Native(_mac('⌃⌥V', 9, ['ctrl', 'alt']));
    await _open(tester, hotkey: hotkey);
    await _openSettings(tester);
    await tester.tap(_category('通用'));
    await _settle(tester);
    await _record(tester, [LogicalKeyboardKey.keyK]);
    expect(hotkey.sets, isEmpty);
    expect(find.textContaining('至少要包含'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Windows 录键使用 Windows 键码与 Ctrl+Alt 写法', (tester) async {
    final hotkey = _Native({
      'keyCode': 0x49,
      'modifiers': ['ctrl', 'alt'],
      'label': 'Ctrl+Alt+I',
    });
    await _open(tester, platform: TargetPlatform.windows, hotkey: hotkey);
    await _openSettings(tester);
    await tester.tap(_category('通用'));
    await _settle(tester);
    expect(_label(tester), 'Ctrl+Alt+I');
    expect(find.textContaining('Ctrl + Shift + Y'), findsOneWidget);
    expect(find.textContaining('全局快捷键读取剪贴板'), findsOneWidget);
    expect(find.text('在资源管理器中打开'), findsNothing);
    await _record(tester, [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.keyK,
    ]);
    expect(hotkey.sets.single['combo'], {
      'keyCode': 0x4B, // VK_K
      'modifiers': ['ctrl', 'alt'],
      'label': 'Ctrl+Alt+K',
    });
    expect(_label(tester), 'Ctrl+Alt+K');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('通用页：原生端支持时显示提示音开关，切换后写回原生端', (tester) async {
    final hotkey = _Native({
      'keyCode': 0x20,
      'modifiers': ['ctrl', 'alt'],
      'label': 'Ctrl+Alt+Space',
    })..sound = true;
    await _open(tester, platform: TargetPlatform.windows, hotkey: hotkey);
    await _openSettings(tester);
    await tester.tap(_category('通用'));
    await _settle(tester);
    const toggle = ValueKey('提示音开关');
    expect(find.text('提示音'), findsOneWidget);
    expect(tester.widget<Switch>(find.byKey(toggle)).value, isTrue);
    await tester.tap(find.byKey(toggle));
    await _settle(tester);
    expect(
      hotkey.calls.where((c) => c.method == 'setCaptureSound').single.arguments,
      false,
    );
    expect(hotkey.sound, isFalse);
    expect(tester.widget<Switch>(find.byKey(toggle)).value, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('原生端没有提示音设置时不显示开关', (tester) async {
    final hotkey = _Native(_mac('⌃⌥V', 9, ['ctrl', 'alt']));
    await _open(tester, hotkey: hotkey);
    await _openSettings(tester);
    await tester.tap(_category('通用'));
    await _settle(tester);
    expect(find.text('提示音'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}

Map<String, Object?> _mac(String label, int code, List<String> modifiers) => {
  'keyCode': code,
  'modifiers': modifiers,
  'label': label,
};
