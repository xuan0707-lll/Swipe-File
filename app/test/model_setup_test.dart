import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';

const _failure = '语音转写工具下载失败。请检查 GitHub 的连接后重试。';

class _Process extends Fake implements Process {
  final _output = StreamController<List<int>>();
  final _exit = Completer<int>();

  @override
  final stdin = IOSink(StreamController<List<int>>()..stream.listen((_) {}));
  @override
  Stream<List<int>> get stdout => _output.stream;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => _exit.future;

  void send(Json event) => _output.add(utf8.encode('${jsonEncode(event)}\n'));

  void finish(int result) {
    _output.close();
    _exit.complete(result);
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    finish(-1);
    return true;
  }
}

class _Models {
  bool ready = false;
  bool failCheck = false;
  int checks = 0;
  final installs = <String>[];
  late _Process current;

  Future<Process> start(String? kind) async {
    current = _Process();
    if (kind != null) {
      installs.add(kind);
      current.send({'message': '正在下载', 'done': 1, 'total': 2});
    } else {
      checks++;
      if (failCheck) {
        current.send({'error': '无法检查本地目录。'});
        current.finish(1);
      } else {
        report();
      }
    }
    return current;
  }

  void report() {
    current.send({
      'supported': true,
      'media': true,
      'free': 10000000000,
      'models': {
        for (final k in ['speech', 'text', 'vision'])
          k: {
            'name': k,
            'present': k != 'speech' || ready,
            'ready': k != 'speech' || ready,
            'packages': true,
            'size': 574041195,
            'needed': 574041195,
          },
      },
    });
    current.finish(0);
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
}

Finder _category(String name) => find.descendant(
  of: find.byKey(const ValueKey('设置分类')),
  matching: find.text(name),
);

Future<_Models> _open(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1230, 800);
  final root = Directory.systemTemp.createTempSync('model-setup-test-');
  final library = Library.open(root, desktop: true);
  final model = LibraryModel(library, preview: true);
  final worker = _Models();
  setModelProcessForTesting(model, worker.start);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    model.dispose();
    library.close();
    root.deleteSync(recursive: true);
  });
  model.seedExamples();
  await tester.pumpWidget(InboxApp(model: model));
  await tester.pumpAndSettle();
  await _tap(tester, find.byTooltip('设置'));
  await _tap(tester, _category('本地模型'));
  expect(worker.checks, 1);
  await _tap(tester, find.text('下载'));
  await _tap(tester, find.text('开始下载'));
  expect(worker.installs, ['speech']);
  expect(find.text('暂停'), findsOneWidget);
  return worker;
}

void main() {
  group('桌面本地模型', () {
    testWidgets('下载失败后切换分类和重新打开设置，保留原错误并能重试', (tester) async {
      final worker = await _open(tester);
      worker.current.send({'error': _failure});
      worker.current.finish(1);
      await tester.pumpAndSettle();
      expect(find.text(_failure), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await _tap(tester, _category('使用引导'));
      await _tap(tester, _category('本地模型'));
      expect(worker.checks, 2);
      expect(find.text(_failure), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await _tap(tester, find.text('完成'));
      await _tap(tester, find.byTooltip('设置'));
      await _tap(tester, _category('本地模型'));
      expect(worker.checks, 3);
      expect(find.text(_failure), findsOneWidget);
      await _tap(tester, find.text('重试'));
      await _tap(tester, find.text('开始下载'));
      expect(find.text(_failure), findsNothing);
      expect(worker.installs, ['speech', 'speech']);
      worker.ready = true;
      worker.report();
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsNothing);
      expect(find.text('已就绪'), findsNWidgets(3));
    });

    testWidgets('关闭设置后下载才失败，重新检查失败也不覆盖原有下载记录', (tester) async {
      final worker = await _open(tester);
      await _tap(tester, find.text('完成'));
      worker.current.send({'error': _failure});
      worker.current.finish(1);
      await tester.pumpAndSettle();
      worker.failCheck = true;
      await _tap(tester, find.byTooltip('设置'));
      await _tap(tester, _category('本地模型'));
      expect(find.text('无法检查本地目录。'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      worker.failCheck = false;
      await _tap(tester, find.byTooltip('重新检查'));
      expect(find.text('无法检查本地目录。'), findsNothing);
      expect(find.text(_failure), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(worker.installs, ['speech']);
    });

    testWidgets('暂停后重新检查仍可继续，检查发现已就绪时移除旧提示', (tester) async {
      final worker = await _open(tester);
      await _tap(tester, find.text('暂停'));
      expect(find.text('继续'), findsOneWidget);
      await _tap(tester, find.byTooltip('重新检查'));
      expect(worker.checks, 2);
      expect(find.text('继续'), findsOneWidget);
      expect(find.textContaining('下载已暂停'), findsOneWidget);
      await _tap(tester, find.text('继续'));
      await _tap(tester, find.text('开始下载'));
      expect(worker.installs, ['speech', 'speech']);
      worker.current.send({'error': _failure});
      worker.current.finish(1);
      await tester.pumpAndSettle();
      expect(find.text(_failure), findsOneWidget);
      worker.ready = true;
      await _tap(tester, find.byTooltip('重新检查'));
      expect(worker.checks, 3);
      expect(find.text(_failure), findsNothing);
      expect(find.text('重试'), findsNothing);
      expect(find.text('已就绪'), findsNWidgets(3));
    });
  }, skip: !Platform.isMacOS && !Platform.isWindows);
}
