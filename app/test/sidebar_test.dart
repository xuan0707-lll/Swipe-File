import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

Future<LibraryModel> _open(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  final root = Directory.systemTemp.createTempSync('inbox-sidebar-');
  final library = Library.open(root, desktop: size.width >= 860);
  final model = LibraryModel(library, preview: true);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  model.seedExamples();
  final id = library.create(
    '抖音样例笔记',
    '---\n平台: "抖音"\n作者: "某位作者"\n来源: "https://v.douyin.com/abc/"\n---\n\n正文。',
    folder: '抖音',
  );
  library.moveDocuments([id], library.createFolder('AI 工具'));
  model.changed();
  await tester.pumpWidget(InboxApp(model: model));
  await tester.pumpAndSettle();
  return model;
}

Finder _folderIcon(String name) => find.descendant(
  of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first,
  matching: find.byIcon(CupertinoIcons.folder),
);

void main() {
  testWidgets('首页侧栏占屏幕大半，文件夹和文案左边缘依次返回', (tester) async {
    await _open(tester, const Size(390, 844));
    Future<void> back() async {
      await tester.dragFrom(const Offset(4, 310), const Offset(250, 2));
      await tester.pumpAndSettle();
    }

    expect(find.text('文件夹'), findsNothing);
    await back();
    final rect = tester.getRect(find.byType(Drawer));
    expect(rect.left, 0);
    expect(rect.width, closeTo(390 * .84, 1));
    expect(rect.height, 844);
    await tester.tap(find.text('AI 工具'));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    await tester.tap(find.text('抖音样例笔记').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('打开侧栏'), findsNothing);
    await back();
    expect(find.text('AI 工具'), findsOneWidget);
    await back();
    expect(find.text('灵感库'), findsOneWidget);
    expect(find.byType(Drawer), findsNothing);
  });

  testWidgets('侧栏分为顶部、来源、我的文件夹三组', (tester) async {
    await _open(tester, const Size(1230, 800));
    double y(String text) => tester.getTopLeft(find.text(text).first).dy;
    for (final label in [
      '全部文案',
      '最近收藏',
      '待处理',
      '画面识别',
      '来源',
      '抖音',
      '小红书',
      '哔哩哔哩',
      '我的文件夹',
      '使用指南',
      'AI 工具',
    ]) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(y('画面识别'), lessThan(y('来源')));
    expect(y('来源'), lessThan(y('抖音')));
    expect(y('哔哩哔哩'), lessThan(y('我的文件夹')));
    expect(y('我的文件夹'), lessThan(y('使用指南')));
    // Platform folders are sources, not listed again as my folders.
    expect(find.text('抖音'), findsOneWidget);
    for (final source in Library.sources) {
      final mark = find.descendant(
        of: find.byKey(const ValueKey('侧栏')),
        matching: find.byKey(ValueKey('${source}图标')),
      );
      expect(tester.getSize(mark), const Size(17, 17));
    }
    // A note filed in my folder is still found under its source.
    await tester.tap(find.text('抖音'));
    await tester.pumpAndSettle();
    expect(find.text('抖音样例笔记'), findsWidgets);
    await tester.tap(find.text('小红书'));
    await tester.pumpAndSettle();
    expect(find.text('抖音样例笔记'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的文件夹标题和来源一样只占一行，加号与下方的更多按钮对齐', (tester) async {
    final model = await _open(tester, const Size(1230, 800));
    // Default width, then the narrowest the sidebar goes before the rail.
    for (final side in [null, '120']) {
      if (side != null) {
        model.library.setSetting('layout.side', side);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(InboxApp(model: model));
        await tester.pumpAndSettle();
      }
      final mine = tester.getSize(find.text('我的文件夹'));
      final source = tester.getSize(find.text('来源'));
      expect(mine.height, source.height, reason: '宽度 $side 时换行了');
      expect(
        tester.getSize(find.byKey(const ValueKey('我的文件夹标题'))).height,
        tester.getSize(find.byKey(const ValueKey('来源标题'))).height,
      );
      final plus = tester.getRect(find.byTooltip('新建文件夹'));
      final more = tester.getRect(find.byTooltip('管理AI 工具'));
      expect(plus.right, moreOrLessEquals(more.right, epsilon: 0.5));
      // The header sits clear of the first folder row.
      expect(tester.getRect(find.text('我的文件夹')).bottom, lessThan(more.top));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('默认宽度下左下角的同步状态完整显示', (tester) async {
    await _open(tester, const Size(1230, 800));
    final status = find.byKey(const ValueKey('同步状态'));
    final text = tester.widget<Text>(status);
    for (final label in ['已连接', '等待连接']) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: text.style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      expect(
        painter.width,
        lessThanOrEqualTo(tester.getSize(status).width),
        reason: label,
      );
    }
  });

  testWidgets('收到手机同步即显示已连接，持续同步保持在线，失联会自行回到等待连接', (tester) async {
    final model = await _open(tester, const Size(1230, 800));
    expect(find.text('等待连接'), findsOneWidget);
    Future<void> sync() async {
      await model.receiveFromDevice({'v': 1, 'op': 'list'});
      await tester.pump();
    }

    await sync();
    expect(find.text('已连接'), findsOneWidget);
    await tester.pump(const Duration(seconds: 45));
    await sync();
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('已连接'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('等待连接'), findsOneWidget);
    expect(model.connected, isFalse);
  });

  testWidgets('右键更改文件夹颜色，只改文件夹图标颜色', (tester) async {
    final model = await _open(tester, const Size(1230, 800));
    final before = tester.widget<Icon>(_folderIcon('AI 工具'));
    expect(before.size, 17);
    await tester.tap(find.text('AI 工具'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('更改颜色'));
    await tester.pumpAndSettle();
    expect(find.byType(Tooltip), findsWidgets);
    await tester.tap(find.byTooltip('蓝色'));
    await tester.pumpAndSettle();
    expect(model.library.folderColors['AI 工具'], 'blue');
    final after = tester.widget<Icon>(_folderIcon('AI 工具'));
    expect(after.color, isNot(before.color));
    expect(after.size, 17);
    // The golden was rendered on a Mac; glyph antialiasing differs on
    // Windows CI, where the colour checks above still run.
    if (Platform.isMacOS) {
      await expectLater(
        find.byKey(const ValueKey('文件夹图标:AI 工具')),
        matchesGoldenFile('goldens/folder_blue.png'),
      );
    }
    // The same menu restores the default gray.
    await tester.tap(find.text('AI 工具'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('更改颜色'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('默认灰'));
    await tester.pumpAndSettle();
    expect(model.library.folderColors.containsKey('AI 工具'), isFalse);
    expect(tester.widget<Icon>(_folderIcon('AI 工具')).color, before.color);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机长按文件夹也能更改颜色', (tester) async {
    final model = await _open(tester, const Size(390, 844));
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    expect(find.text('来源'), findsOneWidget);
    expect(find.text('我的文件夹'), findsOneWidget);
    await tester.longPress(find.text('AI 工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更改颜色'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('绿色'));
    await tester.pumpAndSettle();
    expect(model.library.folderColors['AI 工具'], 'green');
    expect(tester.takeException(), isNull);
  });
}
