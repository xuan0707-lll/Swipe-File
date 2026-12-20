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
  testWidgets('旧记录按发布文案补标题，保留手改标题和原文件', (tester) async {
    final (model, library) = await _open(tester);
    const header = '---\n平台: "抖音"\n标题来源: "待概括"\n---\n\n';
    const body =
        '$header## 我的备注\n\n不要把备注当作标题。\n\n'
        '## 发布文案\n\n#拍摄 在家录制vlog怎么布光 #拍摄 #vlog#布光#镜头\n\n'
        '## 视频文案转写\n\n你好，今天聊聊布光。';
    final id = library.create('未命名', body);
    final before = library.get(id)!;
    final manual = library.create('我的标题', body);
    final blank = library.create('未命名', '手动创建的空白文案');
    final cover = library.create(
      '未命名',
      '$header## 封面标题\n\n旧封面文字\n\n## 发布文案\n\n#话题 https://example.org/test',
    );
    final speech = library.create(
      '未命名',
      '$header## 发布文案\n\n#话题\n\n## 视频文案转写\n\n雨声为什么能帮助专注？这是第二句话。',
    );
    model.refresh();
    await tester.pumpWidget(InboxApp(model: model));
    await tester.pumpAndSettle();
    expect(_inList(find.text('在家录制vlog怎么布光')), findsOneWidget);
    expect(Entry.doc(library.get(manual)!).title, '我的标题');
    expect(Entry.doc(library.get(blank)!).title, '未命名');
    expect(Entry.doc(library.get(cover)!).title, '旧封面文字');
    expect(Entry.doc(library.get(speech)!).title, '雨声为什么能帮助专注');
    expect(library.get(id)!.revision, before.revision);
    expect(library.get(id)!.title, '未命名');
  });

  testWidgets('标题独占首行，图标与作者在同一行', (tester) async {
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
      final material = find.ancestor(
        of: target,
        matching: find.byType(Material),
      );
      final tint = tester.widget<Material>(material.first).color!;
      expect(tint.b, greaterThan(tint.r));
    }
    expect(author, findsOneWidget);
    expect(_inList(find.textContaining('独特句子')), findsNothing);
    expect(_inList(find.textContaining('抖音 ·')), findsNothing);
    expect(_inList(find.text('今天')), findsOneWidget);
    final icon = _inList(find.byKey(const ValueKey('抖音图标')));
    expect(icon, findsOneWidget);
    // Date stays beside the title. Source and author share the next line.
    final line = tester.getCenter(title).dy;
    expect(tester.getCenter(icon).dy, closeTo(tester.getCenter(author).dy, 2));
    expect(tester.getCenter(_inList(find.text('今天'))).dy, closeTo(line, 3));
    expect(
      tester.getTopLeft(author).dy,
      greaterThan(tester.getBottomLeft(title).dy - 1),
    );
    expect(tester.getTopLeft(icon).dx, closeTo(tester.getTopLeft(title).dx, 1));
    expect(tester.getTopRight(icon).dx, lessThan(tester.getTopLeft(author).dx));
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
