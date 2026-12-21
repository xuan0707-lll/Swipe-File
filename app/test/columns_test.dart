import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

const _side = ValueKey('侧栏');
const _list = ValueKey('文案列表');
const _sideHandle = ValueKey('侧栏分隔线');
const _listHandle = ValueKey('列表分隔线');
Finder get _search => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == '搜索文案',
);

Future<Library> _library(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1230, 800);
  final root = Directory.systemTemp.createTempSync('inbox-columns-');
  final library = Library.open(root, desktop: true);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    library.close();
    root.deleteSync(recursive: true);
  });
  return library;
}

/// Opens the window like a fresh launch on the same library.
Future<void> _launch(WidgetTester tester, Library library) async {
  final model = LibraryModel(library, preview: true);
  addTearDown(model.dispose);
  model.seedExamples();
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(InboxApp(model: model));
  await tester.pumpAndSettle();
}

double _width(WidgetTester tester, Key key) =>
    tester.getSize(find.byKey(key)).width;

Future<void> _drag(WidgetTester tester, Key handle, double dx) async {
  await tester.drag(find.byKey(handle), Offset(dx, 0));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('默认左栏比原来窄，拖动后宽度改变且重新打开后保留', (tester) async {
    final library = await _library(tester);
    await _launch(tester, library);
    final side = _width(tester, _side), list = _width(tester, _list);
    expect(side, lessThan(176));
    await _drag(tester, _sideHandle, 40);
    await _drag(tester, _listHandle, -30);
    expect(_width(tester, _side), closeTo(side + 40, 1));
    expect(_width(tester, _list), closeTo(list - 30, 1));
    await _launch(tester, library);
    expect(_width(tester, _side), closeTo(side + 40, 1));
    expect(_width(tester, _list), closeTo(list - 30, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('左栏拖窄到阈值以下只剩图标，图标带提示', (tester) async {
    final library = await _library(tester);
    await _launch(tester, library);
    await _drag(tester, _sideHandle, -120);
    expect(_width(tester, _side), closeTo(52, 1));
    final inSide = find.descendant(
      of: find.byKey(_side),
      matching: find.text('全部文案'),
    );
    expect(inSide, findsNothing);
    for (final label in ['全部文案', '待处理', '抖音', '小红书', '使用指南']) {
      expect(
        find.descendant(of: find.byKey(_side), matching: find.byTooltip(label)),
        findsOneWidget,
        reason: label,
      );
    }
    for (final source in Library.sources) {
      final mark = find.descendant(
        of: find.byKey(_side),
        matching: find.byKey(ValueKey('${source}图标')),
      );
      final row = find.byTooltip(source);
      expect(tester.getSize(mark), const Size.square(17), reason: source);
      expect(tester.getCenter(mark), tester.getCenter(row), reason: source);
      expect(tester.getSize(row), const Size(52, 38));
    }
    await tester.tap(
      find.descendant(of: find.byKey(_side), matching: find.byTooltip('使用指南')),
    );
    await tester.pumpAndSettle();
    expect(find.text('使用指南'), findsWidgets);
    // Narrow stays narrow after a relaunch, and can be widened again.
    await _launch(tester, library);
    expect(_width(tester, _side), closeTo(52, 1));
    await _drag(tester, _sideHandle, 120);
    expect(_width(tester, _side), greaterThan(120));
    expect(tester.takeException(), isNull);
  });

  testWidgets('待处理红点与时钟独立定位，待处理数量变化不挤动时钟', (tester) async {
    final lib = await _library(tester);
    await _launch(tester, lib);
    await _drag(tester, _sideHandle, -120);
    final row = find.descendant(
      of: find.byKey(_side),
      matching: find.byTooltip('待处理'),
    );
    final clock = find.descendant(
      of: row,
      matching: find.byIcon(CupertinoIcons.clock),
    );
    final initial = tester.getCenter(clock);
    expect(initial, tester.getCenter(row));
    lib.enqueue(
      Capture.fromShare('https://v.douyin.com/testqueue', note: '测试'),
    );
    tester.widget<InboxApp>(find.byType(InboxApp)).model.refresh();
    await tester.pumpAndSettle();
    expect(tester.getCenter(clock), initial);
    expect(tester.getCenter(clock), tester.getCenter(row));
    expect(tester.getSize(row), const Size(52, 38));
    final dot = find.descendant(
      of: row,
      matching: find.byKey(const ValueKey('待处理红点')),
    );
    expect(tester.getSize(dot), const Size.square(6));
    expect(tester.getCenter(dot).dx, greaterThan(initial.dx));
    expect(tester.getCenter(dot).dy, lessThan(initial.dy));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.getCenter(clock), initial);
  });

  testWidgets('文案列表可收起，点全部文案恢复', (tester) async {
    final library = await _library(tester);
    await _launch(tester, library);
    final list = _width(tester, _list);
    await _drag(tester, _listHandle, -list);
    expect(find.byKey(_list), findsNothing);
    expect(_search, findsNothing);
    await _launch(tester, library);
    expect(find.byKey(_list), findsNothing);
    await tester.tap(
      find.descendant(of: find.byKey(_side), matching: find.text('全部文案')),
    );
    await tester.pumpAndSettle();
    expect(_search, findsOneWidget);
    expect(_width(tester, _list), closeTo(list, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('两条分隔线热区加宽至 14px，收起后轻拖即可展开，也可一键点开侧栏', (tester) async {
    final library = await _library(tester);
    await _launch(tester, library);
    expect(_width(tester, _sideHandle), 14);
    expect(_width(tester, _listHandle), 14);

    // Collapse side rail, then a short 36px drag pops it straight back open.
    await _drag(tester, _sideHandle, -120);
    expect(_width(tester, _side), closeTo(52, 1));
    await _drag(tester, _sideHandle, 36);
    expect(_width(tester, _side), greaterThan(120));

    // Collapse side rail again, then click the expand button directly.
    await _drag(tester, _sideHandle, -120);
    expect(_width(tester, _side), closeTo(52, 1));
    await tester.tap(find.byTooltip('展开侧栏'));
    await tester.pumpAndSettle();
    expect(_width(tester, _side), greaterThan(120));

    // Collapse list, then a short 36px drag reopens it without a 140px dead zone.
    final list = _width(tester, _list);
    await _drag(tester, _listHandle, -list);
    expect(find.byKey(_list), findsNothing);
    await _drag(tester, _listHandle, 36);
    expect(find.byKey(_list), findsOneWidget);
    expect(_width(tester, _list), closeTo(list, 1));
    expect(tester.takeException(), isNull);
  });
}
