import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

class _EditorModel extends LibraryModel {
  final String image;
  _EditorModel(super.library, this.image) : super(preview: true);
  @override
  Future<String?> pickImage({required String folder}) async => library
      .storeImage(File('assets/icon.png').readAsBytesSync(), folder: folder);
}

Future<_EditorModel> _open(
  WidgetTester tester, {
  double width = 1100,
  bool gallery = false,
  bool brokenDraft = false,
  bool long = false,
  String transcript = '视频口播全文',
  String folder = '哔哩哔哩',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 760);
  final root = Directory.systemTemp.createTempSync('inbox-article-');
  final library = Library.open(root, desktop: width >= 860);
  if (folder == '外层/内层') {
    library.createFolder('外层');
    library.createFolder('内层', parent: '外层');
  }
  final image = library.storeImage(
    File('assets/icon.png').readAsBytesSync(),
    folder: folder,
  );
  library.create('原视频的标题', '''
---
来源: "https://b23.tv/Test"
作者: "测试"
---

## 我想怎么用

保留的批注

${gallery ? '## 图片文字（OCR）\n\n> 按原帖图片顺序识别，个别文字可能有误。\n\n### 第 1 张' : '## $transcript'}

${long ? '很长的文案。' * 500 : '第一句口播。第二句口播。'}

## 概要

这是概要。

## 大纲

1. **开头** 是提问。
2. **主体** 是示范。

## 发布标题

实际发布的标题

## 发布文案

正文 #标签

## 封面标题

封面里的字

![视频封面]($image)

## 附加

![网络图](https://example.invalid/image.png)
''', folder: folder);
  final model = _EditorModel(library, image);
  if (brokenDraft) {
    File(
      '${root.path}/.draft-${model.items.single.id}.json',
    ).writeAsStringSync('{"body":"未完整写入的内容');
  }
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  await tester.pumpWidget(InboxApp(model: model));
  await tester.pumpAndSettle();
  if (width < 860) {
    await tester.tap(find.text('原视频的标题'));
    await tester.pumpAndSettle();
  }
  return model;
}

Finder get _body => find.byKey(const ValueKey('文案正文'));
Finder get _remark => find.byKey(const ValueKey('我的备注'));
const _visualIntro =
    '画面识别：将需要保留视觉参考的作品添加至此，灵感库会提取代表性画面，简要记录场景、构图、色彩及画面变化，便于日后检索与创作参考。每篇笔记均保留作品原链接，需要深入分析时，可通过原链接查看完整作品，或交由支持视频读取的 AI 进一步分析。';
Finder get _title => find.byKey(const ValueKey('笔记标题'));
TextEditingController _field(WidgetTester tester, Finder finder) =>
    tester.widget<TextField>(finder).controller!;
Finder _image(String label) => find.byWidgetPredicate(
  (widget) => widget is Image && widget.semanticLabel == label,
);
Future<void> _menu(WidgetTester tester, String option) async {
  await tester.tap(find.byTooltip('更多操作'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(option));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option));
  await tester.pumpAndSettle();
}

void main() {
  for (final folder in ['', '外层/内层']) {
    testWidgets('在“$folder”插图，编辑器和磁盘深度相同', (tester) async {
      final model = await _open(tester, folder: folder);
      final field = _field(tester, _body);
      await tester.enterText(_body, '正文');
      field.selection = const TextSelection.collapsed(offset: 2);
      await _menu(tester, '插入图片');
      final markup = '![图片](${model.image})';
      expect(field.text, contains(markup));
      expect(model.items.single.markdown, contains(markup));
      expect(model.image, startsWith(folder.isEmpty ? '附件/' : '../../附件/'));
    });
  }

  testWidgets('就地编辑兼容旧笔记，选图插入后正文仍能单独复制', (tester) async {
    final model = await _open(tester);
    final before = model.items.single;
    final field = _field(tester, _body);
    expect(find.byTooltip('文案目录'), findsNothing);
    expect(find.text('编辑'), findsNothing);
    expect(find.text('在哔哩哔哩打开原视频'), findsOneWidget);
    expect(_field(tester, _remark).text, '保留的批注');
    for (final section in ['视频文案转写', '概要', '大纲', '发布标题', '发布文案']) {
      expect(field.text, contains('## $section'));
    }
    expect(field.text, isNot(contains('封面标题')));
    expect(field.text, isNot(contains('灵感编号')));
    expect(_image('视频封面'), findsOneWidget);
    expect(_image('网络图'), findsNothing);
    final changed = field.text.replaceFirst(before.body, '前文后文');
    await tester.enterText(_body, changed);
    field.selection = TextSelection.collapsed(offset: changed.indexOf('后文'));
    await _menu(tester, '插入图片');
    final after = model.items.single;
    expect(after.id, before.id);
    expect(after.markdown, contains('前文\n\n![图片](${model.image})\n\n后文'));
    expect(after.markdown, isNot(contains('封面标题')));
    expect(after.body, '前文\n\n后文');
    expect(after.note, '保留的批注');
    expect(after.url, before.url);
    expect(_image('图片'), findsOneWidget);
    expect(_image('视频封面'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('旧小节名按标准名显示，打开时不改写文件', (tester) async {
    final model = await _open(tester, transcript: '口播正文');
    final before = model.items.single;
    final file = File(model.library.get(before.id)!.path).readAsStringSync();
    final text = _field(tester, _body).text;
    expect(text, contains('## ${NoteFormat.name('transcript')}'));
    expect(text, isNot(contains('口播正文')));
    expect(_field(tester, _remark).text, '保留的批注');
    await tester.pump(const Duration(seconds: 1));
    expect(File(model.library.get(before.id)!.path).readAsStringSync(), file);
    expect(tester.takeException(), isNull);
  });

  for (final width in [1100.0, 390.0]) {
    testWidgets('封面和标题置顶（宽 $width），旧笔记打开不改写，编辑后按新顺序写回', (tester) async {
      final model = await _open(tester, width: width);
      final item = model.items.single;
      final path = model.library.get(item.id)!.path;
      final original = File(path).readAsStringSync();
      final cover = tester.getRect(_image('视频封面'));
      final title = tester.getRect(_title);
      final body = tester.getRect(_body);
      expect(cover.bottom, lessThanOrEqualTo(body.top));
      expect(title.bottom, lessThanOrEqualTo(body.top));
      expect(
        tester.getTopLeft(find.text('在哔哩哔哩打开原视频')).dy,
        lessThan(tester.getTopLeft(_remark).dy),
      );
      if (width >= 860) {
        expect(cover.right, lessThanOrEqualTo(title.left));
        expect(cover.top, lessThanOrEqualTo(title.top + 1));
      } else {
        expect(cover.bottom, lessThanOrEqualTo(title.top));
      }
      final text = _field(tester, _body).text;
      expect(text, isNot(contains('视频封面')));
      final order = ['发布标题', '发布文案', '视频文案转写', '概要', '大纲'];
      final at = [for (final h in order) text.indexOf('## $h')];
      expect(at.every((i) => i >= 0), isTrue, reason: text);
      expect([...at]..sort(), at);
      expect(text.indexOf('## 附加'), greaterThan(text.indexOf('## 发布标题')));
      expect(text, isNot(contains('封面标题')));
      await tester.pump(const Duration(seconds: 1));
      expect(File(path).readAsStringSync(), original);

      await tester.enterText(_remark, '新的批注');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      final saved = File(path).readAsStringSync();
      final head = saved
          .split(RegExp(r'^---$', multiLine: true))
          .last
          .trimLeft();
      expect(head, startsWith('![视频封面]('));
      final rank = [
        for (final h in ['我的备注', ...order]) saved.indexOf('## $h'),
      ];
      expect([...rank]..sort(), rank, reason: saved);
      expect(rank.first, greaterThan(saved.indexOf('![视频封面](')));
      expect(saved, isNot(contains('封面标题')));
      expect(model.items.single.note, '新的批注');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('标题过长默认两行，可以展开', (tester) async {
    final model = await _open(tester);
    final item = model.items.single;
    model.saveInline(item, '很长的标题' * 40, item.markdown);
    await tester.pumpAndSettle();
    final lines = tester.getSize(_title).height;
    expect(find.text('展开'), findsOneWidget);
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(tester.getSize(_title).height, greaterThan(lines * 1.4));
    expect(find.text('收起'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶栏左侧依次为上一篇、下一篇、收藏、更多，右侧只有复制文案', (tester) async {
    await _open(tester);
    final x = [
      for (final t in ['上一篇', '下一篇', '加入收藏', '更多操作'])
        tester.getCenter(find.byTooltip(t)).dx,
    ];
    expect([...x]..sort(), x);
    final copy = tester.getCenter(find.text('复制文案')).dx;
    final reader = tester.getRect(_body);
    expect(x.last, lessThan(reader.center.dx));
    expect(copy, greaterThan(reader.center.dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('画面识别文件夹显示说明，菜单和指南都使用新名称', (tester) async {
    final model = await _open(tester);
    expect(find.textContaining('画面灵感'), findsNothing);
    await tester.tap(find.text('画面识别'));
    await tester.pumpAndSettle();
    expect(find.text(_visualIntro), findsOneWidget);
    model.seedExamples();
    await tester.pumpAndSettle();
    for (final page in model.library.search()) {
      expect(page.markdown, isNot(contains('画面灵感')), reason: page.title);
    }
    expect(model.library.search().any((d) => d.title == '使用画面识别'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机长文直接修改，返回列表时保存未到自动保存时限的内容', (tester) async {
    final model = await _open(tester, width: 390, long: true);
    final field = _field(tester, _body);
    await tester.enterText(_body, '${field.text}\n新的结尾');
    await tester.tap(find.byTooltip('返回文案库'));
    await tester.pumpAndSettle();
    expect(model.items.single.markdown, endsWith('新的结尾'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('原图文链接和逐张图片文字保留，不显示旧识别提示', (tester) async {
    await _open(tester, gallery: true);
    expect(find.text('在哔哩哔哩打开原图文'), findsOneWidget);
    final text = _field(tester, _body).text;
    expect(text, contains('### 第 1 张'));
    expect(text, isNot(contains('按原帖图片顺序识别')));
  });

  testWidgets('写备注时同步的补充内容不会被覆盖', (tester) async {
    final model = await _open(tester);
    final before = model.items.single;
    await tester.enterText(_remark, '我写的内容');
    await model.save(
      before.title,
      '${before.markdown}\n同步改动',
      original: before,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(model.items.single.note, '我写的内容');
    expect(model.items.single.markdown, contains('同步改动'));
    expect(_field(tester, _body).text, contains('同步改动'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('无法读取的旧草稿在再次编辑后保留原始字节', (tester) async {
    final model = await _open(tester, brokenDraft: true);
    expect(find.text('重新读取草稿'), findsOneWidget);
    await tester.enterText(_body, '更新后的正文');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(model.items.single.markdown, contains('更新后的正文'));
    final copies = model.library.root.listSync().whereType<File>().where(
      (file) => file.path.contains('.json.unreadable-'),
    );
    expect(copies.single.readAsStringSync(), '{"body":"未完整写入的内容');
  });

  testWidgets('同一段笔记出现两份修改时保存本机草稿，允许保留两份', (tester) async {
    final model = await _open(tester);
    final before = model.items.single;
    await tester.enterText(
      _body,
      _field(tester, _body).text.replaceFirst(before.body, '本机内容'),
    );
    await model.save(
      before.title,
      before.markdown.replaceFirst(before.body, '同步内容'),
      original: before,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(model.items.single.body, '同步内容');
    expect(_field(tester, _body).text, contains('本机内容'));
    await tester.ensureVisible(find.text('保留两份'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保留两份'));
    await tester.pumpAndSettle();
    expect(model.items.singleWhere((e) => e.folder == '冲突备份').body, '本机内容');
    expect(model.items.singleWhere((e) => e.id == before.id).body, '同步内容');
  });

  testWidgets('仅显式要求时才在电脑端排队读画面，保留平台归档', (tester) async {
    final model = await _open(tester, width: 860);
    final item = model.items.single;
    expect(model.library.isVisual(item.id), isFalse);
    await _menu(tester, '加入画面识别');
    expect(model.library.isVisual(item.id), isTrue);
    expect(model.items.single.folder, item.folder);
    expect(find.textContaining('画面已排队'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
