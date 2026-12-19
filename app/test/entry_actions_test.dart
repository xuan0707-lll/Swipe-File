import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

Future<LibraryModel> _open(WidgetTester tester, {bool phone = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = phone
      ? const Size(390, 844)
      : const Size(1230, 800);
  final root = Directory.systemTemp.createTempSync('entry-actions-');
  final library = Library.open(root, desktop: !phone);
  library.create('原稿', '原稿正文');
  final star = library.create('收藏稿', '收藏稿正文');
  library.setStar(star, true);
  library.enqueue(
    Capture.fromShare('https://v.douyin.com/test/', note: '稍后转写'),
  );
  final model = LibraryModel(library, preview: true);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  await tester.pumpWidget(InboxApp(model: model));
  await tester.pumpAndSettle();
  return model;
}

Future<void> _tap(
  WidgetTester tester,
  String text, {
  bool right = false,
}) async {
  await tester.tap(
    find.text(text).first,
    buttons: right ? kSecondaryButton : kPrimaryButton,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('详情只从屏幕左缘右滑返回，保留检索及刚输入的正文', (tester) async {
    final model = await _open(tester, phone: true);
    final search = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '搜索文案',
    );
    await tester.enterText(search, '原稿');
    await tester.pumpAndSettle();
    await tester.tap(find.text('原稿').last);
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(120, 400), const Offset(240, 1));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回文案库'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('文案正文')), '修改后的正文');
    await tester.dragFrom(const Offset(3, 300), const Offset(215, 1));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回文案库'), findsNothing);
    expect(tester.widget<TextField>(search).controller!.text, '原稿');
    expect(
      model.library.search().firstWhere((d) => d.title == '原稿').text,
      contains('修改后的正文'),
    );
  });

  testWidgets('手机左滑收藏和待处理可确认删除，取消时仍留在列表', (tester) async {
    final model = await _open(tester, phone: true);
    Future<void> swipe(String name) async {
      await tester.drag(find.text(name), const Offset(-215, 2));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    await _tap(tester, '最近收藏');
    await swipe('收藏稿');
    await _tap(tester, '取消');
    expect(find.text('收藏稿'), findsOneWidget);
    await swipe('收藏稿');
    await _tap(tester, '移入回收站');
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    await _tap(tester, '待处理');
    await swipe('稍后转写');
    await _tap(tester, '删除任务');
    expect(model.items.single.title, '原稿');
  });

  testWidgets('最近收藏可只取消收藏，也可以删除文案；右键待处理可以单独删除任务', (tester) async {
    final model = await _open(tester);
    await _tap(tester, '最近收藏');
    await _tap(tester, '收藏稿', right: true);
    expect(find.text('取消收藏'), findsOneWidget);
    await _tap(tester, '删除文案');
    await _tap(tester, '移入回收站');
    expect(model.items.any((e) => e.favorite), isFalse);
    await _tap(tester, '待处理');
    await _tap(tester, '稍后转写', right: true);
    await _tap(tester, '删除任务');
    await _tap(tester, '删除任务');
    expect(model.items.single.title, '原稿');
    expect(find.text('没有待处理的文案'), findsOneWidget);
  });

  testWidgets('手机长按文案仍可多选，也可直接删除，待处理同样可以长按删除', (tester) async {
    final model = await _open(tester, phone: true);
    await tester.longPress(find.text('原稿'));
    await tester.pumpAndSettle();
    expect(find.text('多选'), findsOneWidget);
    await _tap(tester, '删除文案');
    await _tap(tester, '移入回收站');
    expect(find.text('原稿'), findsNothing);
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    await _tap(tester, '待处理');
    await tester.longPress(find.text('稍后转写'));
    await tester.pumpAndSettle();
    await _tap(tester, '删除任务');
    await _tap(tester, '删除任务');
    expect(model.items.single.title, '收藏稿');
  });

  testWidgets('右键只删除指定文案，取消保留原稿，确认后刷新也不复现', (tester) async {
    final model = await _open(tester);
    await _tap(tester, '原稿', right: true);
    await _tap(tester, '删除文案');
    await _tap(tester, '取消');
    expect(model.items.any((e) => e.title == '原稿'), isTrue);
    await _tap(tester, '原稿', right: true);
    await _tap(tester, '删除文案');
    await _tap(tester, '移入回收站');
    model.refresh();
    await tester.pumpAndSettle();
    expect(find.text('原稿'), findsNothing);
    expect(model.items.singleWhere((e) => !e.pending).title, '收藏稿');
    expect(model.library.pending.length, 1);
  });
}
