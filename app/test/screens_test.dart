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
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

const _output = String.fromEnvironment('SCREEN_DIR');
const _fontFile = String.fromEnvironment('SCREEN_FONT_FILE');
const _font = String.fromEnvironment('SCREEN_FONT', defaultValue: 'PingFang');
const _canvasKey = ValueKey('library-preview');
Finder get _editor => find.byKey(const ValueKey('文案正文'));
Finder get _title => find.byKey(const ValueKey('笔记标题'));
Finder get _search => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == '搜索文案',
);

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

Future<LibraryModel> _open(
  WidgetTester tester,
  Size viewport, {
  bool seed = true,
  bool desktop = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  final root = Directory.systemTemp.createTempSync('inbox-screen-test-');
  final library = Library.open(root, desktop: desktop);
  final model = LibraryModel(library, preview: true);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  if (seed) model.seedExamples();
  await tester.pumpWidget(
    RepaintBoundary(
      key: _canvasKey,
      child: InboxApp(model: model),
    ),
  );
  if (_output.isNotEmpty) {
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/icon.png'),
        tester.element(find.byType(Scaffold).first),
      ).timeout(const Duration(seconds: 4)),
    );
  }
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  if (seed) expect(model.items.where((e) => e.folder == '使用指南').length, 11);
  return model;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets('新库在手机上直达指南，侧栏标明当前位置', (tester) async {
    await _open(tester, const Size(390, 844), desktop: false);
    expect(find.text('使用指南'), findsOneWidget);
    await _snapshot(tester, 'phone-guide');
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    expect(find.text('使用指南').hitTestable(), findsOneWidget);
    await _snapshot(tester, 'phone-guide-drawer');
  });

  testWidgets('从添加菜单收藏链接并在示例笔记中核对正文', (tester) async {
    await _open(tester, const Size(1230, 800));
    await tester.enterText(_search, '示例笔记｜视频文案');
    await tester.pumpAndSettle();
    await tester.tap(find.text('示例笔记｜视频文案').first);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_editor).controller!.text, contains('自然光'));
    await _snapshot(tester, 'mac-note');
    await tester.tap(find.byTooltip('添加'));
    await tester.pumpAndSettle();
    expect(find.text('导入历史收藏'), findsOneWidget);
    await _snapshot(tester, 'mac-menu');
    await tester.tap(find.text('收藏链接'));
    await tester.pumpAndSettle();
    Finder field(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );
    await tester.enterText(field('分享链接'), 'https://b23.tv/MockOnly');
    await tester.enterText(field('我的备注（选填）'), '下次试试窗边的自然光');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _snapshot(tester, 'mac-add');
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('图文指南使用同一个临时库，从桌面设置检查安装提示与关于页', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _open(tester, const Size(1230, 800));
    Future<void> show(Finder f, String file) async {
      await tester.tap(f);
      // Bounded pumping works even while a model progress indicator animates.
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      if (file.isNotEmpty) await _snapshot(tester, file);
    }

    await show(find.byTooltip('设置'), 'mac-devices');
    expect(find.text('生成配对码'), findsOneWidget);
    await show(find.text('安装 iPhone 测试版'), 'mac-install');
    if (const String.fromEnvironment('IPHONE_IPA_SHA256').isNotEmpty) {
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '开始安装'))
            .onPressed,
        isNull,
      );
    }
    await show(find.widgetWithText(TextButton, '关闭').last, '');
    for (final entry in {
      '浏览器扩展': 'mac-browser',
      '通用': 'mac-general',
      '本地模型': 'mac-models',
      '关于': 'mac-about',
    }.entries) {
      await show(
        find.descendant(
          of: find.byKey(const ValueKey('设置分类')),
          matching: find.text(entry.key),
        ),
        entry.value,
      );
    }
    expect(find.text('我萱布'), findsOneWidget);
    expect(find.text('项目仓库'), findsOneWidget);
    expect(find.text('GPL-3.0'), findsOneWidget);
  });

  testWidgets('iPhone 可查看首次配对说明，取消后不读取剪贴板，后台收藏不再要求手动拼接动作', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final actions = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(native, (call) async {
      actions.add(call.method);
      if (call.method == 'shortcutIdentity') {
        return {
          'team': 'TEST000001',
          'bundle': 'com.inspirationinbox.inspirationNext.TEST000001',
        };
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(native, null);
      debugDefaultTargetPlatformOverride = null;
    });
    await _open(tester, const Size(390, 844), seed: false, desktop: false);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await _snapshot(tester, 'iphone-setup');
    await tester.tap(find.text('连接电脑'));
    await tester.pumpAndSettle();
    expect(find.text('扫码配对'), findsOneWidget);
    await _snapshot(tester, 'iphone-pair');
    await tester.tap(find.text('输入配对码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(actions.where((a) => a != 'captureSoundEnabled'), isEmpty);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从控制中心收藏'));
    await tester.pumpAndSettle();
    expect(find.textContaining('原视频页面会保留'), findsOneWidget);
    expect(find.text('去新建快捷指令'), findsNothing);
    expect(find.text('开启入库提示'), findsNothing);
    expect(find.textContaining('灵动岛'), findsOneWidget);
    await _snapshot(tester, 'iphone-shortcut');
    expect(actions.where((a) => a != 'captureSoundEnabled'), [
      'captureFailureAlertStatus',
    ]);
    await tester.runAsync(() async {
      await tester.tap(find.text('添加后台收藏快捷指令'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pumpAndSettle();
    expect(actions.where((a) => a != 'captureSoundEnabled'), [
      'captureFailureAlertStatus',
      'shortcutIdentity',
    ]);
    expect(find.textContaining('请先在“设置 → 连接电脑”中完成配对'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('隐私说明'));
    await tester.pumpAndSettle();
    await _snapshot(tester, 'iphone-about');
    await tester.tap(find.text('隐私说明'));
    await tester.pumpAndSettle();
    expect(find.textContaining('相机用于识别配对码'), findsOneWidget);
    await tester.tap(find.text('我知道了'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
    expect(tester.takeException(), isNull);
  });

  testWidgets('正文和侧栏使用固定基准字号，不随窗口放大', (tester) async {
    await _open(tester, const Size(960, 620));
    for (final width in [960.0, 1230.0, 1800.0]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();
      final body = tester.widget<TextField>(_editor);
      expect(body.style?.fontSize, 16);
      expect(body.style?.height, 1.5);
      final title = tester.widget<TextField>(_title);
      expect(title.style?.fontSize, 22);
      expect(tester.widget<Text>(find.text('待处理')).style?.fontSize, 13);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('空库可恢复使用指南，重复恢复不产生副本，搜索空结果不再提示恢复', (tester) async {
    final model = await _open(tester, const Size(1230, 800), seed: false);
    expect(model.items, isEmpty);
    expect(find.text('新建文案'), findsOneWidget);
    expect(find.text('收藏链接'), findsOneWidget);
    await _snapshot(tester, 'mac-welcome');
    await tester.tap(find.text('恢复使用指南'));
    await tester.pumpAndSettle();
    expect(model.items.where((e) => e.folder == '使用指南').length, 11);
    final ids = model.items.map((e) => e.id).toSet();
    model.installGuide(restore: true);
    await tester.pumpAndSettle();
    expect(model.items.map((e) => e.id).toSet(), ids);
    expect(find.text('使用指南'), findsNWidgets(2));
    await tester.enterText(_search, '不存在的内容');
    await tester.pumpAndSettle();
    expect(find.text('恢复使用指南'), findsNothing);
    expect(find.text('没有找到相关文案'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面文案可检索、切换、加星并复制纯正文', (tester) async {
    final model = await _open(tester, const Size(1230, 800));
    final docs = model.items.where((e) => !e.pending).toList();
    final first = docs.singleWhere(
      (e) => e.id == Library.guideId('guide-welcome'),
    );
    final second = docs.singleWhere(
      (e) => e.id == Library.guideId('guide-${guidePages.keys.elementAt(1)}'),
    );
    expect(find.text('使用指南'), findsNWidgets(2));
    expect(find.text('复制文案'), findsOneWidget);
    await _snapshot(tester, 'mac');
    await tester.tap(find.byTooltip('下一篇'));
    await tester.pumpAndSettle();
    expect(find.text(second.title), findsAtLeastNWidgets(2));
    await tester.tap(find.byTooltip('上一篇'));
    await tester.pumpAndSettle();
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tap(find.text('复制文案'));
    await tester.pump();
    expect(copied, first.body);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    // Other guide notes can also name this title. The document ID is unique.
    await tester.enterText(_search, second.id);
    await tester.pumpAndSettle();
    expect(find.text(first.title), findsNothing);
    expect(find.text(second.title), findsAtLeastNWidgets(2));
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    // Clearing the search keeps the note that is on screen open.
    expect(find.text(second.title), findsAtLeastNWidgets(2));
    await tester.tap(find.byTooltip(second.favorite ? '取消收藏' : '加入收藏'));
    await tester.pumpAndSettle();
    expect(
      model.items.firstWhere((e) => e.id == second.id).favorite,
      !second.favorite,
    );
    expect(
      model.items.firstWhere((e) => e.id == first.id).favorite,
      first.favorite,
    );
    await tester.tap(find.text('待处理'));
    await tester.pumpAndSettle();
    expect(find.text('待处理'), findsAtLeastNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('缩窄侧栏后，选中来源仍能保留窄栏布局', (tester) async {
    await _open(tester, const Size(1230, 800));
    await tester.drag(
      find.byKey(const ValueKey('侧栏分隔线')),
      const Offset(-140, 0),
    );
    await tester.pumpAndSettle();
    await _snapshot(tester, 'mac-rail');
    await tester.tap(find.byTooltip('小红书'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const ValueKey('侧栏'))).width, 52);
    expect(find.text('小红书'), findsWidgets);
  });

  testWidgets('侧栏可点空白处收起，批量删除前能取消', (tester) async {
    final model = await _open(tester, const Size(390, 844), desktop: false);
    for (final title in ['周末拍摄清单', '傍晚的光线', '用一张照片讲故事']) {
      model.library.create(title, '拍摄练习');
    }
    model.refresh();
    await tester.pumpAndSettle();
    await tester.tap(find.text('文案库'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    await _snapshot(tester, 'phone-drawer');
    await tester.tapAt(const Offset(373, 300));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    await tester.longPress(find.text('周末拍摄清单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await _snapshot(tester, 'phone-select');
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除选中的 3 篇文案？'), findsOneWidget);
    await _snapshot(tester, 'phone-delete');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(model.library.search(), hasLength(14));
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移入回收站'));
    await tester.pumpAndSettle();
    expect(model.library.search(), hasLength(11));
    expect(model.items.every(isGuideCopy), isTrue);
  });

  testWidgets('手机文案列表和详情可以往返，保留检索条件', (tester) async {
    final model = await _open(tester, const Size(390, 844));
    final e = model.items.firstWhere((v) => !v.pending);
    expect(find.text(e.title), findsOneWidget);
    await _snapshot(tester, 'iphone');
    await tester.tap(find.text(e.title));
    await tester.pumpAndSettle();
    expect(find.text('复制文案'), findsOneWidget);
    expect(tester.widget<TextField>(_editor).style?.fontSize, 16);
    await _snapshot(tester, 'iphone-reader');
    await tester.tap(find.byTooltip('返回文案库'));
    await tester.pumpAndSettle();
    expect(find.text('搜索文案'), findsOneWidget);
    await tester.enterText(_search, e.title);
    await tester.pumpAndSettle();
    await tester.tap(find.text(e.title).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回文案库'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_search).controller!.text, e.title);
    expect(tester.takeException(), isNull);
  });

  testWidgets('小屏新建后直接定位标题，输入 Markdown 后自动保存', (tester) async {
    final model = await _open(tester, const Size(360, 720));
    await tester.tap(find.byTooltip('添加'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建文案'));
    await tester.pumpAndSettle();
    expect(model.items.any((e) => e.title == '未命名'), isTrue);
    expect(tester.widget<TextField>(_title).focusNode?.hasFocus, isTrue);
    await tester.enterText(_title, '标题测试');
    await tester.enterText(_editor, '手动录入的 **中文** 文案。');
    expect(find.text('保存'), findsNothing);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(
      model.items.any(
        (e) => e.title == '标题测试' && e.markdown.contains('**中文**'),
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏链接收藏后可从手机文件夹重查待处理记录', (tester) async {
    final model = await _open(tester, const Size(360, 720), seed: false);
    await tester.tap(find.text('收藏链接'));
    await tester.pumpAndSettle();
    Finder field(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );
    await tester.enterText(
      field('分享链接'),
      '复制这段 https://b23.tv/MockOnly 在 App 中打开。',
    );
    await tester.enterText(field('我的备注（选填）'), '截图时的配色');
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(model.items.single.pending, isTrue);
    expect(model.items.single.url, 'https://b23.tv/MockOnly');
    expect(find.text('截图时的配色'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文案库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('灵感库').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('待处理'));
    await tester.pumpAndSettle();
    expect(find.text('截图时的配色'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面编辑保留来源与标识，只把正文交给编辑区', (tester) async {
    final model = await _open(tester, const Size(960, 620));
    // The guide uses its own display order, independent of filesystem order.
    const title = '一键收藏视频和图文';
    final before = model.items.singleWhere((e) => e.title == title);
    await tester.tap(find.text(title).first);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_editor).controller!.text,
      contains('iPhone 后台收藏'),
    );
    expect(find.text('编辑'), findsNothing);
    expect(
      tester.widget<TextField>(_editor).controller!.text,
      isNot(contains('灵感编号')),
    );
    expect(tester.widget<TextField>(_editor).style?.fontSize, 16);
    await tester.enterText(_editor, '编辑后的第一段。');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    final after = model.items.singleWhere((e) => e.id == before.id);
    expect(after.author, before.author);
    expect(after.body, '编辑后的第一段。');
    expect(tester.takeException(), isNull);
  });
}
