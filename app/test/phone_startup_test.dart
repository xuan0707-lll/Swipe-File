import 'dart:io';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/capture_shortcut.dart';
import 'package:inspiration_next/main.dart';
import 'package:inspiration_next/screens.dart';

class _Phone extends LibraryModel {
  _Phone(super.library);
  bool linked = false;
  @override
  bool get paired => linked || super.paired;
}

// Only the already tested archive preparation is replaced. Present the
// archive through the real iOS method channel and exercise the app lifecycle.
class _PreparedShortcut extends CaptureShortcut {
  _PreparedShortcut(Directory dir) : super(dir, native, (_) async => {});
  @override
  Future<Uint8List> prepare() async => Uint8List(128);
}

class _ImportPhone extends _Phone {
  _ImportPhone(super.library);
  @override
  late final CaptureShortcut captureShortcut = _PreparedShortcut(library.root);
}

void _roundTrip(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

Future<void> _tap(WidgetTester t, String text) async {
  final item = find.text(text).last;
  await t.ensureVisible(item);
  await t.pumpAndSettle();
  await t.tap(item);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('iPhone 从添加页返回直接到开始收藏，不自动运行指令，不改剪贴板，能退回重新添加', (tester) async {
    final root = Directory.systemTemp.createTempSync('phone-return-');
    final store = Library.open(root, desktop: false);
    final model = _ImportPhone(store)..linked = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    var answer = 'opened';
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'captureShortcutReady' => false,
        'captureFailureAlertStatus' => 'ready',
        'captureSoundEnabled' => true,
        'openCaptureShortcut' => answer,
        _ => null,
      };
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      messenger.setMockMethodCallHandler(native, null);
      model.dispose();
      store.close();
      root.deleteSync(recursive: true);
    });
    await model.start();
    await tester.pumpWidget(InboxApp(model: model));
    await tester.pumpAndSettle();
    await _tap(tester, '下一步');
    await _tap(tester, '下一步');
    _roundTrip(tester);
    await tester.pumpAndSettle();
    expect(find.text('添加后台收藏快捷指令'), findsOneWidget);
    for (final result in ['choose', 'export', 'unsupported']) {
      answer = result;
      await _tap(tester, '添加后台收藏快捷指令');
      _roundTrip(tester);
      await tester.pumpAndSettle();
      expect(find.text('添加后台收藏快捷指令'), findsOneWidget);
      expect(model.phoneReady, isFalse);
    }
    answer = 'opened';
    await _tap(tester, '添加后台收藏快捷指令');
    expect(find.text('开始收藏'), findsNothing);
    _roundTrip(tester);
    await tester.pumpAndSettle();
    expect(find.text('开始收藏'), findsOneWidget);
    expect(find.textContaining('已确认快捷收藏入口'), findsNothing);
    expect(model.phoneReady, isFalse);
    await _tap(tester, '上一步');
    _roundTrip(tester);
    await tester.pumpAndSettle();
    expect(find.text('添加后台收藏快捷指令'), findsOneWidget);
    await _tap(tester, '添加后台收藏快捷指令');
    _roundTrip(tester);
    await tester.pumpAndSettle();
    await _tap(tester, '进入灵感库');
    expect(model.phoneReady, isTrue);
    expect(store.pending, isEmpty);
    expect(calls, isNot(contains('beginCaptureShortcutCheck')));
    expect(calls.where((c) => c.toLowerCase().contains('clipboard')), isEmpty);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    final ios = platform == TargetPlatform.iOS;
    testWidgets('首次启动必须配对并核实快捷入口，离线重开保留设置 $platform', (tester) async {
      final root = Directory.systemTemp.createTempSync('phone-start-test-');
      final store = Library.open(root, desktop: false);
      final model = _Phone(store);
      var added = false;
      var requests = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(native, (call) async {
        switch (call.method) {
          case 'captureTileAdded':
          case 'captureShortcutReady':
            return added;
          case 'requestCaptureTile':
            requests++;
            return 'declined';
          case 'beginCaptureShortcutCheck':
            fail('不能写剪贴板或运行测试指令');
          case 'captureFailureAlertStatus':
            return 'ready';
          case 'captureSoundEnabled':
            return true;
        }
        return null;
      });
      debugDefaultTargetPlatformOverride = platform;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
        messenger.setMockMethodCallHandler(native, null);
        model.dispose();
        store.close();
        root.deleteSync(recursive: true);
      });
      await model.start();
      await tester.pumpWidget(InboxApp(model: model));
      await tester.pumpAndSettle();
      expect(find.text('欢迎使用灵感库'), findsOneWidget);
      expect(find.text('跳过'), findsNothing);
      await tester.tapAt(const Offset(8, 10));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryScreen), findsNothing);
      await _tap(tester, '下一步');
      expect(find.text('下一步'), findsNothing);
      await _tap(tester, '扫码配对');
      expect(find.text('输入配对码'), findsOneWidget);
      expect(find.byType(LibraryScreen), findsNothing);
      await _tap(tester, '输入配对码');
      await tester.enterText(find.byType(TextField), 'test-code');
      await _tap(tester, '连接');
      expect(model.paired, isFalse);
      expect(find.text('扫码配对'), findsOneWidget);
      // Simulate the successful native pairing independently of the LAN.
      model.linked = true;
      model.refresh();
      await tester.pumpAndSettle();
      expect(find.text(ios ? '添加后台收藏快捷指令' : '添加灵感库快捷按钮'), findsOneWidget);
      expect(find.text(ios ? '添加灵感库快捷按钮' : '添加后台收藏快捷指令'), findsNothing);
      expect(find.text('下一步'), findsNothing);
      if (ios) {
        expect(find.textContaining('验证并继续'), findsNothing);
        expect(find.textContaining('替换剪贴板'), findsNothing);
      } else {
        await _tap(tester, '添加灵感库快捷按钮');
        await _tap(tester, '检查是否已添加');
        expect(requests, 1);
      }
      expect(model.phoneReady, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(InboxApp(model: model));
      await tester.pumpAndSettle();
      expect(find.byType(LibraryScreen), findsNothing);
      expect(find.text('扫码配对'), findsNothing);
      expect(find.text('欢迎使用灵感库'), findsOneWidget);
      await _tap(tester, '下一步');
      expect(find.textContaining('本机已配对'), findsOneWidget);
      model.refresh();
      await tester.pumpAndSettle();
      expect(find.textContaining('本机已配对'), findsOneWidget);
      await _tap(tester, '下一步');
      added = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('进入灵感库'), findsOneWidget);
      expect(model.phoneReady, isFalse);
      await tester.pumpWidget(const SizedBox());
      added = false;
      await tester.pumpWidget(InboxApp(model: model));
      await tester.pumpAndSettle();
      await _tap(tester, '下一步');
      await _tap(tester, '下一步');
      await _tap(tester, '取消');
      model.refresh();
      await tester.pumpAndSettle();
      expect(find.textContaining('本机已配对'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('欢迎使用灵感库'), findsOneWidget);
      await _tap(tester, '下一步');
      added = true;
      await _tap(tester, '下一步');
      expect(find.text(ios ? '已确认快捷收藏入口。' : '已添加灵感库快捷按钮。'), findsOneWidget);
      expect(find.text('进入灵感库'), findsNothing);
      await _tap(tester, '下一步');
      expect(find.text(ios ? '保存失败通知' : '收藏和转写通知'), findsOneWidget);
      await _tap(tester, '上一步');
      expect(find.text('下一步'), findsOneWidget);
      await _tap(tester, '下一步');
      expect(find.text('进入灵感库'), findsOneWidget);
      await _tap(tester, '进入灵感库');
      expect(model.phoneReady, isTrue);
      expect(find.byType(LibraryScreen), findsOneWidget);
      expect(store.pending, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(InboxApp(model: model));
      await tester.pumpAndSettle();
      expect(find.byType(LibraryScreen), findsOneWidget);
      model.linked = false;
      model.refresh();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryScreen), findsNothing);
      expect(find.text('欢迎使用灵感库'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
