import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';

// Mac / Windows 全局快捷键：复制链接后按键，电脑直接入库并回一句状态。
// The Mac model panel in Settings keeps a progress bar running; pump a bounded time.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late Library library;
  late LibraryModel model;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('inspiration-hotkey-');
    library = Library.open(Directory('${tmp.path}/Mac'), desktop: true);
    model = LibraryModel(library, preview: true);
  });
  tearDown(() {
    model.dispose();
    library.close();
    tmp.deleteSync(recursive: true);
  });

  test('复制的分享文字含作品链接时入库，并回「已入库」', () async {
    final reply = await model.captureFromHotkey(
        '7.43 复制打开抖音 https://v.douyin.com/AbCd123/ 看看【作品】');
    expect(reply, startsWith('已入库'));
    expect(library.pending.length, 1);
  });

  test('同一链接连按两次只排一次队', () async {
    const text = 'https://www.bilibili.com/video/BV1xx411c7mD';
    await model.captureFromHotkey(text);
    final again = await model.captureFromHotkey(text);
    expect(again, startsWith('已入库'));
    expect(library.pending.length, 1);
  });

  test('剪贴板不是作品链接时不入库，提示复制链接', () async {
    final reply = await model.captureFromHotkey('今天天气不错');
    expect(reply, contains('链接'));
    expect(reply, isNot(startsWith('已入库')));
    expect(library.pending, isEmpty);
  });
}
