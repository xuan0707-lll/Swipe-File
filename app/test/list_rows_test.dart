import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

Finder _inList(Finder f) =>
    find.descendant(of: find.byKey(const ValueKey('文案列表')), matching: f);

Future<(LibraryModel, Library)> _open(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1230, 800);
  final root = Directory.systemTemp.createTempSync('inbox-rows-');
  // A phone library on a wide window, so a sync reply can mark progress.
  final library = Library.open(root, desktop: false);
  final model = LibraryModel(library, preview: true);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  return (model, library);
}

void main() {
  testWidgets('每行两行：平台图标、标题、日期 / 作者，不显示摘要和平台名', (tester) async {
    final (model, library) = await _open(tester);
    library.create(
      '抖音的一条笔记',
      '---\n平台: "抖音"\n作者: "某位作者"\n来源: "https://v.douyin.com/abc/"\n---\n\n'
          '## 视频文案转写\n\n这是正文摘要里的独特句子。',
    );
    model.refresh();
    await tester.pumpWidget(InboxApp(model: model));
    await tester.pumpAndSettle();
    final title = _inList(find.text('抖音的一条笔记'));
    final author = _inList(find.text('某位作者'));
    expect(title, findsOneWidget);
    for (final target in [find.text('全部文案').first, title]) {
      final material = find.ancestor(of: target, matching: find.byType(Material));
      final tint = tester.widget<Material>(material.first).color!;
      expect(tint.b, greaterThan(tint.r));
    }
    expect(author, findsOneWidget);
    expect(_inList(find.textContaining('独特句子')), findsNothing);
    expect(_inList(find.textContaining('抖音 ·')), findsNothing);
    expect(_inList(find.text('今天')), findsOneWidget);
    final icon = _inList(find.byKey(const ValueKey('抖音图标')));
    expect(icon, findsOneWidget);
    // Icon and date share the title line; the author is the line below.
    final line = tester.getCenter(title).dy;
    expect(tester.getCenter(icon).dy, closeTo(line, 3));
    expect(tester.getCenter(_inList(find.text('今天'))).dy, closeTo(line, 3));
    expect(tester.getTopLeft(author).dy, greaterThan(tester.getBottomLeft(title).dy - 1));
    expect(tester.getTopLeft(icon).dx, lessThan(tester.getTopLeft(title).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('处理中的行显示 作者 + 小红点 + 转写中，不显示百分比', (tester) async {
    final (model, library) = await _open(tester);
    final c = Capture.fromShare('https://v.douyin.com/abc/', note: '好看');
    library.enqueue(c);
    await library.sync((packet) async {
      if (packet['op'] == 'submit') {
        return {'id': c.id, 'phase': 'queued', 'progress': '正在转写 45%'};
      }
      return {'pages': <String, dynamic>{}};
    });
    model.refresh();
    await tester.pumpWidget(InboxApp(model: model));
    await tester.tap(find.text('待处理').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(model.items.single.processing, isTrue);
    expect(_inList(find.text('转写中')), findsOneWidget);
    for (final text in [find.text('转写中').first, find.text('1').first]) {
      final color = tester.widget<Text>(text).style!.color!;
      expect(color.r, greaterThan(color.b));
    }
    expect(_inList(find.textContaining('%')), findsNothing);
    expect(_inList(find.textContaining('正在转写')), findsNothing);
    expect(_inList(find.byType(CircularProgressIndicator)), findsNothing);
    final marker = _inList(find.byKey(const ValueKey('转写中标记')));
    final dot = tester.getSize(marker);
    final style = tester.widget<Container>(marker).decoration! as BoxDecoration;
    expect(style.color, const Color(0xffff382a));
    expect(dot.width, inInclusiveRange(5, 6));
    expect(dot.height, dot.width);
    expect(tester.takeException(), isNull);
  });
}
