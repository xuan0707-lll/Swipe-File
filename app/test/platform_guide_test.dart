import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';

LibraryModel _library({required bool desktop}) {
  final root = Directory.systemTemp.createTempSync('platform-guide-');
  final library = Library.open(root, desktop: desktop);
  final model = LibraryModel(library, preview: true);
  addTearDown(() {
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  model.installGuide();
  return model;
}

Entry _capture(LibraryModel model) => model.items.singleWhere(
  (entry) => entry.id == Library.guideId('guide-capture'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => debugDefaultTargetPlatformOverride = null);
  test('旧版 iPhone 升级后内置说明移除复制验证文字，保留手改页', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    for (final edited in [false, true]) {
      final dir = Directory.systemTemp.createTempSync('upgrade-iphone-guide-');
      final db = Library.open(dir, desktop: false);
      final app = LibraryModel(db, preview: true);
      addTearDown(() {
        app.dispose();
        db.close();
        dir.deleteSync(recursive: true);
      });
      if (!db.folderPaths.contains('使用指南')) db.createFolder('使用指南');
      db.setSetting('guide.v2', '1');
      db.setSetting('guide.platform.v4', '1');
      db.create(
        '一键收藏视频和图文',
        '旧版复制验证文字',
        folder: '使用指南',
        seedKey: 'guide-capture',
      );
      final item = db.get(Library.guideId('guide-capture'))!;
      if (edited) db.edit(item.id, item.revision, item.title, '我的操作笔记');
      app.installGuide();
      app.refresh();
      expect(_capture(app).markdown, contains(edited ? '我的操作笔记' : '自动进入下一步'));
      expect(_capture(app).markdown, isNot(contains('旧版复制验证文字')));
    }
  });
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    test('使用指南按 $platform 筛选，手机步骤在浏览器扩展之前，缺页回退使用同一版', () {
      debugDefaultTargetPlatformOverride = platform;
      final model = _library(
        desktop:
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.macOS,
      );
      final visible = guideEntries(model.items).toList();
      expect(visible.take(3).map((e) => e.title), [
        '欢迎使用灵感库',
        '连接手机和电脑',
        '一键收藏视频和图文',
      ]);
      final capture = _capture(model);
      final text = visible.map((e) => e.markdown).join('\n');
      final first = switch (platform) {
        TargetPlatform.android => '添加灵感库快捷按钮',
        TargetPlatform.iOS => '添加后台收藏快捷指令',
        _ => '从手机收藏',
      };
      expect(capture.markdown, contains(first));
      expect(
        capture.markdown.indexOf('浏览器扩展'),
        greaterThan(capture.markdown.indexOf(first)),
      );
      expect(capture.markdown, contains('无需复制链接'));
      switch (platform) {
        case TargetPlatform.android:
          expect(
            text,
            isNot(matches(RegExp('iPhone|Apple|Mac|iOS|快捷指令|Windows'))),
          );
          expect(text, contains('检查是否已添加'));
        case TargetPlatform.iOS:
          expect(text, isNot(matches(RegExp('Android|安卓|下拉快捷'))));
          expect(text, contains('存到灵感库'));
          expect(text, contains('自动进入下一步'));
          expect(text, isNot(contains('验证文字')));
        case TargetPlatform.macOS:
          expect(text, isNot(matches(RegExp('Windows|Ctrl'))));
          expect(text, contains('Control + Shift + Y'));
          expect(text, contains('Control + Option + V'));
        case TargetPlatform.windows:
          expect(text, isNot(matches(RegExp('Mac|Apple|iPhone|iOS|⌘|Option'))));
          expect(text, contains('Ctrl + Shift + Y'));
          expect(text, contains('Ctrl + Alt + 空格'));
        default:
          fail('Unexpected platform');
      }
      final fallback = guideEntries([]).toList();
      expect(fallback.map((e) => e.body), visible.map((e) => e.body));
      expect(fallback.every((e) => e.builtInGuide), isTrue);
      final doc = model.library.get(capture.id)!;
      expect(capture.revision, doc.revision);
      expect(capture.markdown, isNot(doc.markdown));
      expect(doc.markdown, contains('iPhone 后台收藏'));
      expect(doc.markdown, contains('安卓快捷收藏'));
    });
  }
  test('分端初始指南跨端同步不产生冲突，正文编辑后保留个人版本', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final computer = _library(desktop: true);
    expect(_capture(computer).markdown, contains('Ctrl + Shift + Y'));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final phone = _library(desktop: false);
    final entry = _capture(phone);
    final initial = await phone.library.sync(computer.library.serve);
    expect((initial.pulled, initial.conflicts), (0, 0));
    final changed = entry.markdown.replaceFirst('## 安卓快捷收藏', '## 自己的收藏方法');
    phone.saveInline(entry, entry.title, changed);
    final result = await phone.library.sync(computer.library.serve);
    expect(result.conflicts, 0);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    computer.refresh();
    expect(_capture(computer).markdown, contains('自己的收藏方法'));
    expect(_capture(computer).markdown, isNot(contains('Ctrl + Shift + Y')));
    expect(computer.library.search(), hasLength(11));
  });
}
