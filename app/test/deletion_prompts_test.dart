import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

Future<LibraryModel> _open(WidgetTester tester, {bool mobile = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = mobile
      ? const Size(390, 844)
      : const Size(1230, 800);
  final root = Directory.systemTemp.createTempSync('delete-confirm-');
  final library = Library.open(root, desktop: !mobile);
  library.create('长文', '正文一');
  library.create('短文', '正文二');
  for (final name in ['视频甲', '视频乙', '视频丙']) {
    library.enqueue(
      Capture.fromShare('https://v.douyin.com/$name', note: name),
    );
  }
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
  Future<void> mark(WidgetTester tester, String title) async {
    await tester.longPress(find.text(title).first);
    await tester.pumpAndSettle();
    await _tap(tester, '多选');
  }

  testWidgets('手机全选删除始终确认，取消保留勾选，不误删弹窗后新增文案', (tester) async {
    final model = await _open(tester, mobile: true);
    tester.view.physicalSize = const Size(320, 690);
    final library = model.library;
    library.setSetting('delete.skipDocumentPrompt', '1');
    await mark(tester, '长文');
    await _tap(tester, '全选');
    await _tap(tester, '删除');
    expect(find.text('删除选中的 2 篇文案？'), findsOneWidget);
    expect(find.text('不再提示'), findsNothing);
    await _tap(tester, '取消');
    expect(library.search(), hasLength(2));
    expect(find.text('取消 (2)'), findsOneWidget);
    await _tap(tester, '删除');
    library.create('新收到', '保存这篇');
    model.refresh();
    await _tap(tester, '移入回收站');
    expect(library.search().single.title, '新收到');
    expect(library.pending, hasLength(3));
    final trash = Directory('${library.documents.parent.path}/回收站');
    expect(
      trash
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.md')),
      hasLength(2),
    );
    expect(find.text('全选'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索缩小多选范围后删除只影响仍在结果中的文案', (tester) async {
    final model = await _open(tester, mobile: true);
    await mark(tester, '长文');
    await _tap(tester, '全选');
    await tester.enterText(find.byType(TextField).first, '短文');
    await tester.pumpAndSettle();
    expect(find.text('取消 (1)'), findsOneWidget);
    expect(find.text('只处理当前列表中勾选的文案'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();
    expect(find.text('取消 (2)'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '短文');
    await tester.pumpAndSettle();
    await _tap(tester, '删除');
    expect(find.text('删除选中的 1 篇文案？'), findsOneWidget);
    await _tap(tester, '移入回收站');
    expect(model.library.search().single.title, '长文');
  });

  testWidgets('批量删除遇到外部编辑，整批保留而不部分删除', (tester) async {
    final model = await _open(tester, mobile: true);
    await mark(tester, '长文');
    await _tap(tester, '全选');
    await _tap(tester, '删除');
    final last = model.library.search().last;
    model.library.edit(last.id, last.revision, last.title, '弹窗期间更新');
    await _tap(tester, '移入回收站');
    expect(model.library.search(), hasLength(2));
    expect(model.library.get(last.id)!.markdown, contains('弹窗期间更新'));
  });

  test('升级只更新没有改动过的原始指南，不恢复已删除指南', () {
    final root = Directory.systemTemp.createTempSync('guide-titles-');
    final lib = Library.open(root, desktop: false);
    final model = LibraryModel(lib, preview: true);
    try {
      lib.setSetting('guide.v2', '1');
      lib.setSetting('guide.shortcut.v1', '1');
      String seed(String key, String title) => lib.create(
        title,
        '---\n使用指南: "$key"\n---\n\n示例内容\n',
        folder: '使用指南',
        seedKey: 'guide-$key',
      );
      final id = seed('capture', '如何一键收藏视频和图文');
      final removed = seed('help', '常见问题');
      lib.deleteDocuments({removed: lib.get(removed)!.revision});
      final moved = seed('folders', '已移走的指南');
      lib.moveDocuments([moved], lib.createFolder('私人'));
      final edited = seed('pair', '如何连接手机和电脑');
      lib.edit(edited, lib.get(edited)!.revision, '我修改的标题', '不覆盖');
      final mine = lib.create('如何记录灵感', '个人笔记');
      model.installGuide();
      model.installGuide();
      expect(lib.get(id)!.title, '一键收藏视频和图文');
      final body = lib.get(id)!.markdown;
      expect(body, contains('Control + Shift + Y'));
      expect(body, contains('Ctrl + Shift + Y'));
      expect(body.indexOf('无需复制链接'), greaterThan(0));
      expect(body.indexOf('通过剪贴板收藏'), greaterThan(body.indexOf('无需复制链接')));
      expect(body, contains('iPhone 后台收藏'));
      expect(lib.get(removed), isNull);
      expect(lib.get(moved)!.folder, '私人');
      expect(lib.get(moved)!.title, '已移走的指南');
      expect(lib.get(edited)!.title, '我修改的标题');
      expect(lib.get(edited)!.markdown, contains('不覆盖'));
      expect(lib.get(mine)!.title, '如何记录灵感');
      expect(lib.search(), hasLength(4));
    } finally {
      model.dispose();
      lib.close();
      root.deleteSync(recursive: true);
    }
  });

  testWidgets('勾选后取消不生效，单条任务和单篇文案分别记住不再提示', (tester) async {
    final model = await _open(tester);
    Future<void> remove(String name, String action) async {
      await _tap(tester, name, right: true);
      await _tap(tester, action);
    }

    await _tap(tester, '待处理');
    await remove('视频甲', '删除任务');
    expect(find.text('不再提示'), findsOneWidget);
    await _tap(tester, '不再提示');
    await _tap(tester, '取消');
    expect(model.library.pending, hasLength(3));
    await remove('视频甲', '删除任务');
    await _tap(tester, '不再提示');
    await _tap(tester, '删除任务');
    await remove('视频乙', '删除任务');
    expect(find.byType(AlertDialog), findsNothing);
    expect(model.library.pending, hasLength(1));
    await _tap(tester, '全部文案');
    await remove('长文', '删除文案');
    expect(find.text('删除这篇文案？'), findsOneWidget);
    await _tap(tester, '不再提示');
    await _tap(tester, '移入回收站');
    await remove('短文', '删除文案');
    expect(model.library.search(), isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    await _tap(tester, '待处理');
    await remove('视频丙', '删除任务');
    expect(model.library.pending, isEmpty);
  });

  testWidgets('待处理清空始终提醒，弹窗期间新到的任务和已完成文案均保留', (tester) async {
    final model = await _open(tester);
    expect(find.text('清空'), findsNothing);
    await _tap(tester, '待处理');
    await _tap(tester, '清空');
    expect(find.text('清空全部 3 条待处理任务？'), findsOneWidget);
    expect(find.textContaining('已生成的文案会保留'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    await _tap(tester, '取消');
    expect(model.library.pending, hasLength(3));

    await _tap(tester, '清空');
    final late = Capture.fromShare('https://v.douyin.com/new', note: '新任务');
    await model.library.processNext(
      (_) async => {'status': 'ready', 'title': '刚生成', 'markdown': '已完成。'},
    );
    model.library.enqueue(late);
    model.refresh();
    await tester.pumpAndSettle();
    await _tap(tester, '确认清空');
    expect(model.library.pending.single['id'], late.id);
    expect(model.library.search('已完成。').single.title, '刚生成');
    expect(model.library.search(), hasLength(3));
  });

  testWidgets('手机已关闭单条提醒，筛选后清空全部仍需确认并说明范围', (tester) async {
    final model = await _open(tester, mobile: true);
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    await _tap(tester, '待处理');
    await tester.drag(find.text('视频丙'), const Offset(-230, 0));
    await tester.pumpAndSettle();
    await _tap(tester, '不再提示');
    await _tap(tester, '删除任务');
    final search = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '搜索文案',
    );
    await tester.enterText(search, '视频乙');
    await tester.pumpAndSettle();
    await _tap(tester, '清空');
    expect(find.text('清空全部 2 条待处理任务？'), findsOneWidget);
    expect(find.textContaining('1 条未显示在当前搜索结果中'), findsOneWidget);
    expect(find.text('不再提示'), findsNothing);
    await _tap(tester, '确认清空');
    expect(model.library.pending, isEmpty);
    expect(find.text('清空'), findsNothing);
    expect(model.library.search(), hasLength(2));
  });

  testWidgets('手机重启后左滑删除文案沿用上次选择，任务仍单独确认', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    final root = Directory.systemTemp.createTempSync('delete-reopen-');
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      root.deleteSync(recursive: true);
    });
    for (final initial in [true, false]) {
      final lib = Library.open(root, desktop: false);
      if (initial) {
        lib.create('先删', '正文');
        lib.create('后删', '正文');
        lib.enqueue(Capture.fromShare('https://v.douyin.com/late', note: '待办'));
      }
      final model = LibraryModel(lib, preview: true);
      try {
        await tester.pumpWidget(InboxApp(model: model));
        await tester.pumpAndSettle();
        await tester.drag(
          find.text(initial ? '先删' : '后删'),
          const Offset(-230, 0),
        );
        await tester.pumpAndSettle();
        if (initial) {
          await _tap(tester, '不再提示');
          await _tap(tester, '移入回收站');
        } else {
          expect(find.byType(AlertDialog), findsNothing);
          expect(lib.search(), isEmpty);
          await tester.tap(find.byTooltip('打开侧栏'));
          await tester.pumpAndSettle();
          await _tap(tester, '待处理');
          await tester.drag(find.text('待办'), const Offset(-230, 0));
          await tester.pumpAndSettle();
          expect(find.text('删除这条待处理任务？'), findsOneWidget);
          await _tap(tester, '取消');
          expect(lib.pending, hasLength(1));
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        model.dispose();
        lib.close();
      }
    }
  });
}
