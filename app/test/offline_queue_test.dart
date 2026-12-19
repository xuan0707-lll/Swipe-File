import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

void main() {
  late Directory tmp;
  late Directory inbox;
  late Library phone;
  late List<Capture> clips;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('offline-inbox-');
    inbox = Directory('${tmp.path}/Inbox')..createSync();
    phone = Library.open(
      Directory('${tmp.path}/InspirationInboxNext'),
      desktop: false,
    );
    clips = [
      for (var i = 1; i <= 3; i++)
        Capture.fromJson({
          ...Capture.fromShare(
            'https://v.douyin.com/offline$i/',
            note: '离线收藏$i',
          ).toJson(),
          'createdAt': '2026-12-19T03:20:0$i.123Z',
        }),
    ];
    for (final c in clips.reversed) {
      File(
        '${inbox.path}/${c.id}.json',
      ).writeAsStringSync(jsonEncode(c.toJson()), flush: true);
    }
  });
  tearDown(() {
    phone.close();
    tmp.deleteSync(recursive: true);
  });

  testWidgets('手机离线重开后首页直接显示待处理数量，刷新不重复，点入能看见原链接', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = LibraryModel(phone, preview: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(InboxApp(model: model));
    await tester.pumpAndSettle();
    final badge = find.byKey(const ValueKey('mobilePendingShortcut'));
    expect(badge, findsOneWidget);
    expect(
      find.descendant(of: badge, matching: find.text('待处理 3')),
      findsOneWidget,
    );
    model.refresh();
    await tester.pumpAndSettle();
    await tester.tap(badge);
    await tester.pumpAndSettle();
    expect(find.text('已存到手机，等待同步'), findsNWidgets(3));
    await tester.tap(find.text('离线收藏2'));
    await tester.pumpAndSettle();
    expect(find.textContaining(clips[1].url), findsOneWidget);
  });

  test('断网后重启，接收中断后重发，电脑按收藏先后逐条转写，文案回到手机才出队', () async {
    final mac = Library.open(Directory('${tmp.path}/Mac'), desktop: true);
    final permit = Completer<void>();
    final done = Completer<void>();
    final starts = <String>[];
    final desktop = LibraryModel(
      mac,
      processor: (c) async {
        starts.add(c.id);
        await permit.future;
        return {
          'status': 'ready',
          'title': c.note,
          'markdown': '## 视频口播全文\n\n测试内容 ${c.note}。\n',
        };
      },
    );
    desktop.addListener(() {
      if (!done.isCompleted && mac.pending.isEmpty && mac.search().length == 3)
        done.complete();
    });
    try {
      expect(phone.importInbox(inbox).added, 3);
      await expectLater(
        phone.sync((_) async => throw const SocketException('电脑合盖')),
        throwsA(isA<SocketException>()),
      );
      phone.close();
      phone = Library.open(
        Directory('${tmp.path}/InspirationInboxNext'),
        desktop: false,
      );
      expect(phone.importInbox(inbox).added, 0);
      expect(phone.pending, hasLength(3));
      await expectLater(
        phone.sync((request) async {
          await desktop.receiveFromDevice(request);
          throw const SocketException('电脑已落盘，回执丢失');
        }),
        throwsA(isA<SocketException>()),
      );
      await phone.sync(desktop.receiveFromDevice);
      expect(starts, [clips.first.id]);
      expect(mac.pending, hasLength(3));
      expect(phone.pending, hasLength(3));
      permit.complete();
      await done.future.timeout(const Duration(seconds: 5));
      expect(starts, clips.map((c) => c.id));
      expect(phone.pending, hasLength(3));
      await phone.sync(desktop.receiveFromDevice);
      expect(phone.pending, isEmpty);
      expect(phone.importInbox(inbox).added, 0);
      expect(phone.search(), hasLength(3));
      for (final c in clips) {
        expect(phone.get(c.key)?.text, contains(c.note));
      }
    } finally {
      if (!permit.isCompleted) permit.complete();
      desktop.dispose();
      await Future<void>.delayed(Duration.zero);
      mac.close();
    }
  });
}
