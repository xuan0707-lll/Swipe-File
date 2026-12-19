import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

Finder get _title => find.byKey(const ValueKey('笔记标题'));
Finder get _remark => find.byKey(const ValueKey('我的备注'));
Finder get _body => find.byKey(const ValueKey('文案正文'));
Finder get _cover =>
    find.byWidgetPredicate((w) => w is Image && w.semanticLabel == '视频封面');

Future<(LibraryModel, Library)> _open(
  WidgetTester tester, {
  double width = 1230,
  String platform = '抖音',
  String url = 'https://v.douyin.com/abc/',
  String extra = '',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 820);
  final root = Directory.systemTemp.createTempSync('inbox-note-header-');
  final library = Library.open(root, desktop: width >= 860);
  final image = library.storeImage(File('assets/icon.png').readAsBytesSync());
  library.create('一条带封面的笔记', '''
---
平台: "$platform"
作者: "某位作者"
来源: "$url"
---

![视频封面]($image)

## 我的备注

## 发布文案

发布时写的话。
$extra
## 视频文案转写

第一句口播。
''');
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
  if (width < 860) {
    await tester.tap(find.text('一条带封面的笔记'));
    await tester.pumpAndSettle();
  }
  return (model, library);
}

void main() {
  for (final width in [1230.0, 390.0]) {
    testWidgets('笔记顶部：封面左，作者 → 标题 → 在平台打开原视频（宽 $width）', (tester) async {
      await _open(tester, width: width);
      // The list row shows the author too; the note is the last match.
      final author = find.text('某位作者').last;
      final link = find.text('在抖音打开原视频');
      expect(find.text('某位作者'), findsWidgets);
      expect(link, findsOneWidget);
      expect(
        tester.getTopLeft(author).dy,
        lessThan(tester.getTopLeft(_title).dy),
      );
      expect(
        tester.getBottomLeft(_title).dy,
        lessThanOrEqualTo(tester.getTopLeft(link).dy),
      );
      if (width >= 860) {
        expect(
          tester.getRect(_cover).right,
          lessThan(tester.getTopLeft(author).dx),
        );
      }
      // Author near body size, title one step smaller than before (25.9).
      final authorSize = tester.widget<Text>(author).style!.fontSize!;
      expect(authorSize, greaterThanOrEqualTo(15));
      final titleSize = tester.widget<TextField>(_title).style!.fontSize!;
      expect(titleSize, lessThan(25));
      expect(titleSize, greaterThan(authorSize));
      final style = tester.widget<Text>(link).style!;
      expect(style.decoration, TextDecoration.underline);
      expect(style.color, const Color(0xff095dc7));
      expect(style.decorationColor, style.color);
      final copy = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '复制文案'),
      );
      expect(copy.style!.backgroundColor!.resolve({}), const Color(0xff1479fb));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('链接文字随平台变化', (tester) async {
    await _open(
      tester,
      platform: '哔哩哔哩',
      url: 'https://www.bilibili.com/video/BV1xx411c7mD',
    );
    expect(find.text('在哔哩哔哩打开原视频'), findsOneWidget);
    expect(find.text('在抖音打开原视频'), findsNothing);
  });

  testWidgets('我的备注一行，标签与占位同字号，占位淡灰色', (tester) async {
    await _open(tester);
    final label = find.descendant(
      of: find.byKey(const ValueKey('我的备注一行')),
      matching: find.text('我的备注'),
    );
    expect(label, findsOneWidget);
    final field = tester.widget<TextField>(_remark);
    expect(field.decoration!.hintText, '写下收藏的理由…');
    final labelStyle = tester.widget<Text>(label).style!;
    expect(field.decoration!.hintStyle!.fontSize, labelStyle.fontSize);
    expect(field.style!.fontSize, labelStyle.fontSize);
    final hint = field.decoration!.hintStyle!.color!;
    expect(
      hint.computeLuminance(),
      greaterThan(labelStyle.color!.computeLuminance()),
    );
    expect(
      tester.getCenter(label).dy,
      closeTo(tester.getCenter(_remark).dy, 3),
    );
    // Then the caption and the transcript, in that order.
    final text = tester.widget<TextField>(_body).controller!.text;
    expect(text.indexOf('## 发布文案'), lessThan(text.indexOf('## 视频文案转写')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('旧笔记的封面标题不显示，打开不改写，编辑保存后去掉', (tester) async {
    final (model, library) = await _open(tester, extra: '\n## 封面标题\n\n封面里的字\n');
    final id = model.items.single.id;
    final path = library.get(id)!.path;
    final original = File(path).readAsStringSync();
    expect(original, contains('## 封面标题'));
    final body = tester.widget<TextField>(_body).controller!.text;
    expect(body, isNot(contains('封面标题')));
    expect(body, isNot(contains('封面里的字')));
    await tester.pump(const Duration(seconds: 1));
    expect(File(path).readAsStringSync(), original);
    await tester.enterText(_body, '$body\n补一句。');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    final saved = File(path).readAsStringSync();
    expect(saved, isNot(contains('封面标题')));
    expect(saved, isNot(contains('封面里的字')));
    expect(saved, contains('发布时写的话。'));
    expect(saved, contains('补一句。'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶栏按钮同高、同一垂直位置', (tester) async {
    await _open(tester);
    final buttons = [
      find.byTooltip('上一篇'),
      find.byTooltip('下一篇'),
      find.byTooltip('加入收藏'),
      find.byTooltip('更多操作'),
      find.ancestor(of: find.text('复制文案'), matching: find.byType(FilledButton)),
    ];
    final rects = [for (final b in buttons) tester.getRect(b)];
    for (final r in rects) {
      expect(r.height, closeTo(rects.first.height, .5));
      expect(r.center.dy, closeTo(rects.first.center.dy, .5));
    }
    expect(tester.takeException(), isNull);
  });
}
