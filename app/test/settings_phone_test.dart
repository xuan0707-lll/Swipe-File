import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/capture_shortcut.dart';
import 'package:inspiration_next/main.dart';

// Obsidian mobile settings, measured from its stylesheet (see spec 9).
const _item = 16.0, _description = 12.8, _group = 16.0, _secondary = 15.0;
const _rowHeight = 44.0, _icon = 20.0;

class _DelayedShortcut extends CaptureShortcut {
  _DelayedShortcut(Directory root, this.ready)
    : super(
        root,
        native,
        (_) async => throw StateError('No network in a widget test'),
      );
  final Completer<Uint8List> ready;
  @override
  Future<Uint8List> prepare() => ready.future;
}

class _SetupModel extends LibraryModel {
  _SetupModel(Library store, this.captureShortcut)
    : super(store, preview: true);
  @override
  final CaptureShortcut captureShortcut;
}

Future<List<MethodCall>> _open(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.iOS,
  double textScale = 1,
  Completer<Uint8List>? shortcut,
  String Function()? alertStatus,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  final calls = <MethodCall>[];
  var sound = true;
  var authorized = false;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(native, (call) async {
    calls.add(call);
    switch (call.method) {
      case 'openUrl':
        return true;
      case 'openCaptureShortcut':
        return 'opened';
      case 'exportCaptureShortcut':
        return 'export';
      case 'captureFailureAlertStatus':
        return alertStatus?.call() ?? (authorized ? 'ready' : 'request');
      case 'enableCaptureFailureAlerts':
        authorized = true;
        return true;
      case 'captureSoundEnabled':
        return sound;
      case 'setCaptureSound':
        sound = call.arguments as bool;
        return sound;
    }
    return null;
  });
  final root = Directory.systemTemp.createTempSync('inbox-phone-settings-');
  final library = Library.open(root, desktop: false);
  final model = shortcut == null
      ? LibraryModel(library, preview: true)
      : _SetupModel(library, _DelayedShortcut(root, shortcut));
  addTearDown(() {
    messenger.setMockMethodCallHandler(native, null);
    debugDefaultTargetPlatformOverride = null;
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  await tester.pumpWidget(InboxApp(model: model));
  await tester.pumpAndSettle();
  await tester.tap(find.text('设置'));
  await tester.pumpAndSettle();
  return calls;
}

TextStyle _style(WidgetTester tester, String text) {
  final widget = tester.widget<Text>(find.text(text).last);
  return DefaultTextStyle.of(
    tester.element(find.text(text).last),
  ).style.merge(widget.style);
}

Finder _row(String label) => find.byKey(ValueKey('设置项:$label'));

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('手机回收站单篇恢复与逐层返回 $platform', (tester) async {
      await _open(tester, platform: platform);
      final model = tester.widget<InboxApp>(find.byType(InboxApp)).model;
      final lib = model.library;
      final id = lib.create('手机回收测试', '原始内容');
      lib.deleteDocument(id, lib.get(id)!.revision);
      await tester.tap(_row('文案管理'));
      await tester.pumpAndSettle();
      await tester.tap(_row('回收站'));
      await tester.pumpAndSettle();
      expect(find.text('手机回收测试'), findsOneWidget);
      await tester.tap(find.text('恢复'));
      await tester.pumpAndSettle();
      expect(find.text('没有可恢复的文案'), findsOneWidget);
      expect(model.items.singleWhere((e) => e.id == id).body, '原始内容');
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(_row('回收站'), findsOneWidget);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
    testWidgets('手机关于页分别打开作者主页、全部仓库，协议仅留在 GitHub $platform', (tester) async {
      final calls = await _open(tester, platform: platform);
      expect(find.text('开源协议'), findsNothing);
      expect(find.text('GPL-3.0'), findsNothing);
      expect(find.text('项目仓库'), findsNothing);
      final os = platform == TargetPlatform.iOS ? 'iOS' : 'Android';
      final urls = {
        '我萱布': 'https://github.com/xuan0707-lll',
        '全部仓库': 'https://github.com/xuan0707-lll?tab=repositories',
        '用户反馈':
            'https://github.com/xuan0707-lll/Swipe-File/issues/new?template=feedback.yml&version=$appVersion&platform=$os',
      };
      expect(find.text('Swipe File'), findsOneWidget);
      for (final item in urls.entries) {
        final label = find.text(item.key);
        await tester.ensureVisible(label);
        await tester.pumpAndSettle();
        expect(_style(tester, item.key).decoration, TextDecoration.underline);
        await tester.tap(label);
        await tester.pumpAndSettle();
        expect(calls.last.method, 'openUrl');
        expect(calls.last.arguments, item.value);
      }
      debugDefaultTargetPlatformOverride = null;
    });
    testWidgets('窄屏放大文字后可逐一访问关于页链接 $platform', (tester) async {
      await _open(tester, platform: platform, textScale: 1.4);
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpAndSettle();
      for (final text in ['我萱布', '全部仓库', '用户反馈']) {
        final link = find.widgetWithText(TextButton, text);
        await tester.ensureVisible(link);
        await tester.pumpAndSettle();
        expect(link.hitTestable(), findsOneWidget);
        expect(tester.getRect(link).right, lessThanOrEqualTo(320));
      }
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
  testWidgets('手机设置字号与行高对标 Obsidian 手机版', (tester) async {
    await _open(tester);
    final title = find.byKey(const ValueKey('设置标题'));
    expect(tester.widget<Text>(title).data, '设置');
    expect(_style(tester, '设置').fontSize, isNot(isNull));
    final titleStyle = tester.widget<Text>(title).style!;
    expect(titleStyle.fontSize, _item);
    expect(tester.getCenter(title).dx, closeTo(195, 1));

    final group = _style(tester, '设备');
    expect(group.fontSize, _group);
    expect(group.fontWeight, FontWeight.w600);
    expect(group.color!.computeLuminance(), greaterThan(0.1));

    expect(_style(tester, '连接电脑').fontSize, _item);
    expect(_style(tester, '未配对').fontSize, _secondary);
    expect(tester.getSize(_row('连接电脑')).height, _rowHeight);
    final icon = tester.widget<Icon>(
      find.descendant(of: _row('连接电脑'), matching: find.byType(Icon)).first,
    );
    expect(icon.size, _icon);
    expect(_style(tester, '链接存进手机时播放提示音').fontSize, _description);
    expect(tester.takeException(), isNull);
  });

  testWidgets('跟随系统文字缩放，行高随之增加', (tester) async {
    await _open(tester, textScale: 1.4);
    expect(tester.getSize(_row('连接电脑')).height, greaterThan(_rowHeight));
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置从左边缘右滑只返回一层', (tester) async {
    await _open(tester);
    await tester.tap(_row('连接电脑'));
    await tester.pumpAndSettle();
    Future<void> back() async {
      await tester.dragFrom(const Offset(5, 300), const Offset(180, 1));
      await tester.pumpAndSettle();
    }

    await back();
    expect(find.text('设备'), findsOneWidget);
    await back();
    expect(find.byKey(const ValueKey('设置标题')), findsNothing);
    expect(find.byTooltip('打开侧栏'), findsOneWidget);
  });

  testWidgets('二级页可进入与返回', (tester) async {
    await _open(tester);
    await tester.tap(_row('连接电脑'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('设置标题'))).data,
      '连接电脑',
    );
    expect(find.text('扫码配对'), findsOneWidget);
    expect(find.text('设备'), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('设备'), findsOneWidget);
    await tester.tap(_row('软件更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('当前版本'), findsOneWidget);
    expect(find.textContaining('设备连接”里管理续签'), findsOneWidget);
    expect(find.textContaining('TestFlight'), findsNothing);
    expect(find.text('检查更新'), findsNothing);
    // The system back gesture also returns to the list, not out of settings.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('设备'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('设备'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iPhone 打开收藏说明后才可主动授权失败通知', (tester) async {
    final calls = await _open(tester);
    await tester.tap(_row('从控制中心收藏'));
    await tester.pumpAndSettle();
    expect(
      calls.where((c) => c.method == 'enableCaptureFailureAlerts'),
      isEmpty,
    );
    final button = find.text('开启保存失败通知');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      calls.where((c) => c.method == 'enableCaptureFailureAlerts'),
      hasLength(1),
    );
    expect(find.textContaining('已允许灵感库'), findsOneWidget);
  });
  testWidgets('横幅关闭时不声称已开启，返回后重新读取权限且不会要求重新授权', (tester) async {
    var status = 'settings';
    final calls = await _open(tester, alertStatus: () => status);
    await tester.tap(_row('从控制中心收藏'));
    await tester.pumpAndSettle();
    expect(find.textContaining('选取“存到灵感库”'), findsOneWidget);
    expect(find.textContaining("原生按钮会打开 App"), findsOneWidget);
    final open = find.text('前往通知设置');
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.textContaining('已允许灵感库'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    status = 'ready';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('已允许灵感库'), findsOneWidget);
    expect(open, findsNothing);
    expect(
      calls.where((c) => c.method == 'enableCaptureFailureAlerts'),
      hasLength(1),
    );
  });
  testWidgets('后台收藏只请求一次系统导入，不运行指令或虚报安装成功，可导出备用文件', (tester) async {
    final ready = Completer<Uint8List>();
    final calls = await _open(tester, shortcut: ready);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.tap(_row('从控制中心收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加后台收藏快捷指令'));
    await tester.pump();
    await tester.tap(find.text('正在准备快捷指令…'));
    final bytes = Uint8List.fromList([65, 69, 65, 49, ...List.filled(64, 0)]);
    ready.complete(bytes);
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.method), [
      'captureSoundEnabled',
      'captureFailureAlertStatus',
      'openCaptureShortcut',
    ]);
    expect(calls.last.arguments, bytes);
    expect(find.textContaining('系统页面确认'), findsOneWidget);
    expect(find.textContaining('无需替换'), findsOneWidget);
    expect(find.textContaining('已安装成功'), findsNothing);
    expect(find.textContaining('已添加成功'), findsNothing);
    expect(find.textContaining('快捷指令已验证'), findsNothing);
    await tester.tap(find.textContaining('存到“文件”后打开'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'exportCaptureShortcut');
    expect(calls.last.arguments, bytes);
    expect(find.textContaining('存到灵感库.shortcut'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('准备时返回上一级，不延迟打开系统快捷指令', (tester) async {
    final ready = Completer<Uint8List>();
    final calls = await _open(tester, shortcut: ready);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.tap(_row('从控制中心收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加后台收藏快捷指令'));
    await tester.pump();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    ready.complete(Uint8List(64));
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.method), [
      'captureSoundEnabled',
      'captureFailureAlertStatus',
    ]);
  });
  testWidgets('提示音开关接原生通道', (tester) async {
    final calls = await _open(tester, platform: TargetPlatform.android);
    expect(calls.map((c) => c.method), contains('captureSoundEnabled'));
    final toggle = find.descendant(
      of: _row('提示音'),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final set = calls.where((c) => c.method == 'setCaptureSound').single;
    expect(set.arguments, false);
    expect(tester.widget<Switch>(toggle).value, isFalse);
    // Control Center shortcuts only exist on iPhone.
    expect(_row('从控制中心收藏'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
