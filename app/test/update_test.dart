import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_core/update.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';
import 'package:path/path.dart' as p;

/// Stands in for GitHub: a fixed answer, and a "download" that writes bytes.
class FakeChecker extends UpdateChecker {
  UpdateOffer? offer;
  bool failCheck = false, failDownload = false;
  bool offline = false;
  int checks = 0;
  FakeChecker(Directory root)
    : super(
        currentVersion: appVersion,
        platform: 'test',
        stateFile: File(p.join(root.path, 'update.json')),
      );
  @override
  Future<UpdateOffer?> check() async {
    checks++;
    if (failCheck) throw const UpdateException('暂时无法检查更新，请稍后再试。');
    return offer;
  }

  @override
  Future<UpdateOffer?> checkAutomatically() => check();

  @override
  Future<File> download(
    UpdateOffer offer,
    File target, {
    void Function(int received, int? total)? onProgress,
    UpdateCancel? cancel,
  }) async {
    onProgress?.call(50, 100);
    if (offline)
      throw const UpdateException('无法连接下载服务器，请检查网络。', canUseBrowser: true);
    if (failDownload) throw const UpdateException('下载的文件未通过校验，未安装。');
    onProgress?.call(100, 100);
    target.parent.createSync(recursive: true);
    return target..writeAsStringSync('package');
  }
}

UpdateOffer offer({bool installable = true}) => UpdateOffer(
  version: '0.5.0',
  appBytes: 129700000,
  downloadBytes: installable ? 60907899 : null,
  previousVersion: appVersion,
  previousBytes: 126300000,
  notes: '新增 Windows 版',
  platform: 'test',
  download: installable
      ? Uri.parse(
          'https://github.com/$updateRepository/releases/download/v0.5.0/SwipeFile-Android-0.5.0.apk',
        )
      : null,
  sha256: installable ? 'a' * 64 : null,
  page: Uri.parse('https://github.com/OWNER/REPO/releases/tag/v0.5.0'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows 便携版拒绝覆盖旧包或资料库所在的程序目录', () {
    final temp = Directory.systemTemp.createTempSync('portable-guard-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final program = Directory(p.join(temp.path, '灵感库 桌面版'))..createSync();
    final separate = Directory('${program.path}-资料')..createSync();
    void check(Directory data) => checkWindowsProgramFolder(program, data);
    expect(() => check(separate), throwsA(isA<UpdateException>()));
    File(p.join(program.path, 'portable-files.json')).writeAsStringSync('{}');
    check(separate);
    expect(() => check(program), throwsA(isA<UpdateException>()));
    final inside = Directory(p.join(program.path, '文案'))..createSync();
    expect(() => check(inside), throwsA(isA<UpdateException>()));
    if (!Platform.isWindows) {
      final alias = Link(p.join(temp.path, 'alias'))..createSync(inside.path);
      expect(
        () => check(Directory(alias.path)),
        throwsA(isA<UpdateException>()),
      );
    }
  });

  test('软件版本号与 pubspec.yaml 一致', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(
      r'^version:\s*([^\s+]+)',
      multiLine: true,
    ).firstMatch(pubspec)![1];
    expect(appVersion, version);
  });

  test('两端启动时 iOS 正式应用也会检查更新', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final root = Directory.systemTemp.createTempSync('ios-update-');
    final lib = Library.open(root, desktop: false);
    final app = LibraryModel(lib);
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      app.dispose();
      lib.close();
      root.deleteSync(recursive: true);
    });
    expect(app.updates.checker?.platform, 'ios');
  });

  late Directory tmp;
  late Library library;
  late LibraryModel model;
  late FakeChecker checker;
  final calls = <MethodCall>[];

  Future<void> open(
    WidgetTester tester, {
    required TargetPlatform platform,
    bool desktop = false,
    bool newVersion = false,
    bool firstRun = false,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = desktop
        ? const Size(1230, 800)
        : const Size(390, 844);
    tmp = Directory.systemTemp.createTempSync('inspiration-update-ui-');
    library = Library.open(
      Directory(p.join(tmp.path, 'lib')),
      desktop: desktop,
    );
    if (!firstRun) library.create('我的文案', '草稿');
    checker = FakeChecker(tmp);
    if (newVersion) {
      checker.offer = offer(installable: platform != TargetPlatform.iOS);
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    model = LibraryModel(library, preview: true, updateChecker: checker);
    calls.clear();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call);
      return call.method == 'installUpdate' ? 'installer' : null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(native, null);
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      model.dispose();
      library.close();
      tmp.deleteSync(recursive: true);
    });
    model.seedExamples();
    await tester.pumpWidget(InboxApp(model: model));
    await tester.pumpAndSettle();
  }

  Future<void> settings(WidgetTester tester) async {
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('软件更新'));
    await tester.pumpAndSettle();
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('从后台打开时发现刚发布的新版，短暂失焦不重新请求 $platform', (tester) async {
      await open(tester, platform: platform);
      expect(checker.checks, 1);
      checker.offer = offer(installable: platform == TargetPlatform.android);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(checker.checks, 1);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(checker.checks, 2);
      expect(find.text('发现新版本'), findsOneWidget);
      await tester.tap(find.text('稍后提醒'));
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('两端启动后在主界面直接显示更新，稍后提醒保留红点 $platform', (tester) async {
      await open(tester, platform: platform, newVersion: true);
      expect(checker.checks, 1);
      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);
      expect(find.text('稍后提醒'), findsOneWidget);
      expect(calls.where((call) => call.method == 'installUpdate'), isEmpty);
      await tester.tap(find.text('稍后提醒'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('设置，有新版本'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('发现新版本'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('两端启动后 iPhone 的立即更新提供电脑端步骤，不调用安卓安装器', (tester) async {
    await open(tester, platform: TargetPlatform.iOS, newVersion: true);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('手动续签'), findsOneWidget);
    expect(calls.where((c) => c.method == 'installUpdate'), isEmpty);
    expect(find.text('发现新版本'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('设置页可检查更新：没有新版本时显示「已是最新版本」', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    await settings(tester);
    expect(find.text('当前版本 $appVersion'), findsOneWidget);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(checker.checks, 2);
    expect(find.text('已是最新版本'), findsOneWidget);
    expect(find.text('立即更新'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('检查失败时说明原因，不弹错误框', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    checker.failCheck = true;
    await settings(tester);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法检查更新，请稍后再试。'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('安卓有新版本时显示版本号；立即更新校验后交给系统安装器', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    checker.offer = offer();
    await settings(tester);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('有新版本 0.5.0'), findsOneWidget);
    expect(find.text('新增 Windows 版'), findsOneWidget);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    final install = calls.where((c) => c.method == 'installUpdate').toList();
    expect(install, hasLength(1));
    expect(install.single.arguments, p.join(tmp.path, 'updates', 'update.apk'));
    expect(
      File(install.single.arguments as String).readAsStringSync(),
      'package',
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('主界面和设置均划去旧版本，分别显示新版展开大小与下载量', (t) async {
    await open(t, platform: TargetPlatform.android, newVersion: true);
    void verifySizes() {
      final old = t.widget<Text>(find.text('当前版本 $appVersion'));
      expect(old.style?.decoration, TextDecoration.lineThrough);
      expect(find.textContaining('126.3 MB'), findsOneWidget);
      expect(find.textContaining('129.7 MB'), findsOneWidget);
      expect(find.textContaining('60.91 MB'), findsOneWidget);
    }

    verifySizes();
    await t.tap(find.text('稍后提醒'));
    await t.pumpAndSettle();
    await settings(t);
    verifySizes();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('安卓网络失败时点浏览器下载打开同一官方 APK，不自动安装', (t) async {
    await open(t, platform: TargetPlatform.android, newVersion: true);
    checker.offline = true;
    await t.tap(find.text('立即更新'));
    await t.pumpAndSettle();
    expect(find.textContaining('无法连接下载服务器'), findsOneWidget);
    expect(calls.where((c) => c.method == 'installUpdate'), isEmpty);
    await t.tap(find.text('用浏览器下载'));
    await t.pumpAndSettle();
    expect(calls.last.method, 'openUrl');
    expect(calls.last.arguments, checker.offer!.download.toString());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('安卓系统拒绝签名冲突时保留原应用，不引导绕过校验', (t) async {
    await open(t, platform: TargetPlatform.android, newVersion: true);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(native, (
      call,
    ) async {
      if (call.method == 'installUpdate')
        throw PlatformException(code: 'signature');
      return null;
    });
    await t.tap(find.text('立即更新'));
    await t.pumpAndSettle();
    expect(find.textContaining('签名'), findsOneWidget);
    expect(find.text('用浏览器下载'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('安卓缺少安装许可时，说明开启后如何继续', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      native,
      (call) async => call.method == 'installUpdate' ? 'settings' : null,
    );
    await model.updates.installOffer(offer());
    expect(model.updates.message, contains('允许来自此来源'));
    expect(model.updates.message, contains('立即更新'));
  });

  testWidgets('校验失败不安装，原版本不受影响', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    checker.offer = offer();
    checker.failDownload = true;
    await settings(tester);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(find.text('下载的文件未通过校验，未安装。'), findsOneWidget);
    expect(calls.where((c) => c.method == 'installUpdate'), isEmpty);
    expect(find.text('立即更新'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iPhone 只提示新版本，点按打开更新说明', (tester) async {
    await open(tester, platform: TargetPlatform.iOS);
    checker.offer = offer(installable: false);
    await settings(tester);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('有新版本 0.5.0'), findsOneWidget);
    expect(find.text('立即更新'), findsNothing);
    await tester.tap(find.text('去电脑更新（查看步骤）'));
    await tester.pumpAndSettle();
    expect(find.text('更新 iPhone 上的灵感库'), findsOneWidget);
    await tester.tap(find.text('查看发布说明').last);
    await tester.pumpAndSettle();
    final openUrl = calls.where((c) => c.method == 'openUrl').toList();
    expect(openUrl.single.arguments, offer().page.toString());
    expect(calls.where((c) => c.method == 'installUpdate'), isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  test('Mac 更新：等原程序退出后替换 .app 并重新打开', () async {
    final dir = Directory.systemTemp.createTempSync('inspiration-mac-update-');
    addTearDown(() => dir.deleteSync(recursive: true));
    File marker(String app) => File(p.join(app, 'Contents', 'version.txt'));
    final app = p.join(dir.path, '灵感库·预览版.app');
    final staging = dir.createTempSync('.swipe-update-').path;
    final replacement = p.join(staging, '灵感库·预览版.app');
    marker(app)
      ..createSync(recursive: true)
      ..writeAsStringSync('0.2.2');
    marker(replacement)
      ..createSync(recursive: true)
      ..writeAsStringSync('0.3.0');
    File(p.join(app, 'Contents', 'old-only.txt')).writeAsStringSync('');
    final running = await Process.start('/bin/sleep', ['1']);
    await startMacReplace(
      waitPid: running.pid,
      replacement: replacement,
      app: app,
      staging: staging,
      open: [
        '/bin/sh',
        '-c',
        r'''
folder="${0%/*}/${2#--swipe-update=}"
echo $$ > "$folder/started"
echo opened > "$0.opened"
echo $$ > "$folder/ready"
''',
      ],
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(marker(app).readAsStringSync(), '0.2.2', reason: '原程序退出前不替换');
    await running.exitCode;
    final opened = File('$app.opened');
    for (var i = 0; i < 50 && Directory(staging).existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(opened.existsSync(), isTrue, reason: '替换后重新打开');
    expect(marker(app).readAsStringSync(), '0.3.0');
    expect(File(p.join(app, 'Contents', 'old-only.txt')).existsSync(), isFalse);
    expect(Directory(staging).existsSync(), isFalse);
    expect(
      dir
          .listSync()
          .map((e) => p.basename(e.path))
          .where((n) => n.contains('.old.')),
      isEmpty,
    );
  }, skip: !Platform.isMacOS);

  for (final scenario in ['启动失败', '未收到回执', '旧程序尚未退出']) {
    test('Mac 更新遇到${scenario}时保留原程序和旁边的用户文件', () async {
      final dir = Directory.systemTemp.createTempSync('mac-guard-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final app = p.join(dir.path, '灵感库 测试.app');
      final stage = dir.createTempSync('.swipe-update-').path;
      final replacement = p.join(stage, '新版.app');
      File marker(String path) => File(p.join(path, 'version'));
      for (final path in [app, replacement, '$app.new']) {
        marker(path)
          ..createSync(recursive: true)
          ..writeAsStringSync(path);
      }
      final busy = scenario == '旧程序尚未退出';
      await startMacReplace(
        waitPid: busy ? pid : 2147483646,
        replacement: replacement,
        app: app,
        staging: stage,
        attempts: 3,
        open: [
          '/bin/sh',
          '-c',
          r'if [ "$2" = "--update-rolled-back" ]; then touch "$0.recovered"; exit 0; fi; ' +
              (scenario == '未收到回执' ? '/bin/sleep 0.6' : 'exit 1'),
        ],
      );
      final recovered = File('$app.recovered');
      if (busy) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        expect(recovered.existsSync(), isFalse);
      } else {
        for (var i = 0; i < 50 && !recovered.existsSync(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(recovered.existsSync(), isTrue);
      }
      expect(marker(app).readAsStringSync(), app);
      expect(marker('$app.new').readAsStringSync(), '$app.new');
    }, skip: !Platform.isMacOS);
  }

  testWidgets('自动检查发现新版本时，电脑侧栏提示「有新版本」', (tester) async {
    await open(
      tester,
      platform: TargetPlatform.windows,
      desktop: true,
      newVersion: true,
    );
    expect(checker.checks, 1);
    expect(find.text('发现新版本'), findsOneWidget);
    await tester.tap(find.text('稍后提醒'));
    await tester.pumpAndSettle();
    expect(find.text('有新版本 0.5.0'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('自动检查发现新版本时，手机底部设置标签提示「有新版本」', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    checker.offer = offer();
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('新增 Windows 版'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    expect(calls.where((c) => c.method == 'installUpdate'), isEmpty);
    await tester.tap(find.text('稍后提醒'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('设置，有新版本'), findsOneWidget);
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('主界面点击立即更新才下载并交给安卓安装器', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    checker.offer = offer();
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'installUpdate'), hasLength(1));
    expect(find.text('发现新版本'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('设置页不叠加提醒，回到主界面才显示，失败后能重试', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    await settings(tester);
    checker.offer = offer();
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsNothing);
    await tester.tap(find.text('完成').first);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    checker.failDownload = true;
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未通过校验'), findsOneWidget);
    expect(calls.where((c) => c.method == 'installUpdate'), isEmpty);
    checker.failDownload = false;
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'installUpdate'), hasLength(1));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('没有更新和检查失败时保持安静，手动检查不重复弹窗', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsNothing);
    checker.failCheck = true;
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsNothing);
    checker.failCheck = false;
    checker.offer = offer();
    await settings(tester);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成').first);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('主界面首帧后检查，进入后台期间不提醒，恢复后只弹一次', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    expect(checker.checks, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    checker.offer = offer();
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    await tester.tap(find.text('稍后提醒'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    final reopened = LibraryModel(
      library,
      preview: true,
      updateChecker: checker,
    );
    addTearDown(reopened.dispose);
    await tester.pumpWidget(InboxApp(model: reopened));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.bySemanticsLabel('设置，有新版本'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('编辑期间不弹窗，离开输入框后才显示', (tester) async {
    await open(tester, platform: TargetPlatform.macOS, desktop: true);
    final field = find.byType(EditableText).last;
    await tester.enterText(field, '还在编辑');
    await tester.pump();
    checker.offer = offer();
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('首次引导期间不弹窗，退出指南后显示', (tester) async {
    await open(
      tester,
      platform: TargetPlatform.macOS,
      desktop: true,
      newVersion: true,
      firstRun: true,
    );
    expect(find.text('发现新版本'), findsNothing);
    await tester.tap(find.text('全部文案').first);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('正在操作主界面时延后提醒', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    final pointer = await tester.startGesture(const Offset(135, 420));
    checker.offer = offer();
    await model.updates.autoCheck();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsNothing);
    await pointer.up();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
