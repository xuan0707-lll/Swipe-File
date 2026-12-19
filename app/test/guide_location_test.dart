import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

final _phones = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});

Future<LibraryModel> _open(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = defaultTargetPlatform == TargetPlatform.iOS
      ? const Size(390, 844)
      : const Size(360, 760);
  final temp = Directory.systemTemp.createTempSync('guide-location-');
  final library = Library.open(
    Directory('${temp.path}/support'),
    desktop: false,
    documentParent: Directory('${temp.path}/documents')..createSync(),
  );
  final model = LibraryModel(library, preview: true);
  addTearDown(() {
    model.dispose();
    library.close();
    temp.deleteSync(recursive: true);
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  model.installGuide();
  await tester.pumpWidget(InboxApp(model: model));
  await tester.pumpAndSettle();
  return model;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _switchTo(WidgetTester tester, String section) async {
  await _tap(tester, find.byTooltip('打开侧栏'));
  // The current section name can also appear below the drawer.
  await _tap(tester, find.text(section).hitTestable());
  expect(find.byTooltip('打开侧栏').hitTestable(), findsOneWidget);
}

// The phone list is lazy. Check the actual list delegate, including rows
// beyond the viewport, instead of counting titles built for the first frame.
int _rows(WidgetTester tester) {
  final lists = tester.widgetList<ListView>(find.byType(ListView));
  return lists.isEmpty ? 0 : lists.single.childrenDelegate.estimatedChildCount!;
}

Map<String, String> _documents(LibraryModel model) => {
  for (final doc in model.library.search()) doc.id: doc.markdown,
};

void main() {
  testWidgets('删过指南的库重启后可读完整内置页，原文件和回收站保持不变', (tester) async {
    final model = await _open(tester);
    final lib = model.library;
    final originals = lib.search();
    final trash = lib.deleteDocuments({
      for (final doc in originals) doc.id: doc.revision,
    });
    final backups = {
      for (final path in trash.values) path: File(path).readAsStringSync(),
    };
    model.refresh();
    await tester.pumpWidget(const SizedBox());
    model.installGuide();
    await tester.pumpWidget(InboxApp(model: model));
    await tester.pumpAndSettle();
    expect(find.text('打开使用指南'), findsOneWidget);
    await _switchTo(tester, '使用指南');
    expect(_rows(tester), 11);
    await _tap(tester, find.text(guidePages['welcome']!.$1));
    expect(find.text('内置指南 · 只读'), findsOneWidget);
    expect(find.byTooltip('加入收藏'), findsNothing);
    await _tap(tester, find.byTooltip('返回文案库'));
    await _tap(tester, find.byTooltip('添加'));
    expect(find.text('多选'), findsNothing);
    expect(lib.search(), isEmpty);
    expect(backups, hasLength(11));
    for (final e in backups.entries) {
      expect(File(e.key).readAsStringSync(), e.value);
    }
  }, variant: _phones);

  testWidgets('旧库只补显示缺页，保留用户编辑和移走的文案', (tester) async {
    final model = await _open(tester);
    final lib = model.library;
    final id = Library.guideId('guide-welcome');
    final saved = lib.get(id)!;
    lib.edit(id, saved.revision, '我写的欢迎页', '我修改的内容');
    final moved = lib.search().last;
    lib.moveDocuments([moved.id], lib.createFolder('私人'));
    model.refresh();
    await tester.pumpAndSettle();
    expect(find.text('我写的欢迎页'), findsOneWidget);
    expect(_rows(tester), 11);
    await _switchTo(tester, '全部文案');
    expect(_rows(tester), 1);
    expect(find.text(moved.title), findsOneWidget);
    expect(lib.get(id)!.markdown, contains('我修改的内容'));
    expect(lib.get(moved.id)!.folder, '私人');
  }, variant: _phones);

  testWidgets('手机新库默认选中使用指南，11 篇预置内容只在指南中展示', (tester) async {
    final model = await _open(tester);
    expect(_documents(model), hasLength(11));
    expect(find.text('使用指南'), findsOneWidget);
    expect(_rows(tester), 11);
    expect(find.text(guidePages['welcome']!.$1), findsOneWidget);
    await _switchTo(tester, '全部文案');
    expect(_rows(tester), 0);
    await _switchTo(tester, '使用指南');
    expect(_rows(tester), 11);
  }, variant: _phones);

  testWidgets('从指南新建普通文案，自动保存后能在全部文案找到，删除不影响指南', (tester) async {
    final model = await _open(tester);
    final guides = _documents(model);
    await _switchTo(tester, '使用指南');
    await _tap(tester, find.byTooltip('添加'));
    await _tap(tester, find.text('新建文案'));
    const title = '手机上的第一篇文案';
    const body = '这段话来自用户自己的笔记。';
    await tester.enterText(find.byKey(const ValueKey('笔记标题')), title);
    await tester.enterText(find.byKey(const ValueKey('文案正文')), body);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('返回文案库'));
    await _switchTo(tester, '全部文案');
    expect(find.text(title), findsOneWidget);
    expect(_rows(tester), 1);
    final saved = model.library.search().singleWhere(
      (doc) => doc.title == title,
    );
    expect(saved.markdown, contains(body));
    await tester.drag(find.text(title), const Offset(-230, 0));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('移入回收站'));
    expect(_rows(tester), 0);
    expect(model.library.get(saved.id), isNull);
    expect(_documents(model), guides);
    await _switchTo(tester, '使用指南');
    expect(_rows(tester), 11);
  }, variant: _phones);

  testWidgets('全部文案保留与指南同名、正文提到指南或存进指南文件夹的普通笔记', (tester) async {
    final model = await _open(tester);
    final sameTitle = guidePages['welcome']!.$1;
    model.library.create(sameTitle, '同名的个人笔记');
    model.library.create('整理标签', '我在记录元数据的格式。\n使用指南: "welcome"');
    model.library.create('自己的例子', '随手记下的内容', folder: '使用指南');
    model.refresh();
    await tester.pumpAndSettle();
    await _switchTo(tester, '全部文案');
    expect(_rows(tester), 3);
    for (final title in [sameTitle, '整理标签', '自己的例子']) {
      expect(find.text(title), findsOneWidget);
    }
    await _tap(tester, find.text(sameTitle));
    final editor = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('文案正文')),
        matching: find.byType(EditableText),
      ),
    );
    expect(editor.controller.text, contains('同名的个人笔记'));
  }, variant: _phones);
}
