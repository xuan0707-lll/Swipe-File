import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/controller.dart';
import 'package:inspiration_next/main.dart';
import 'package:path/path.dart' as p;

// Windows CI starts the packaged exe with --startup-check=<report> and reads
// the report back; a GUI process has no reliable stdout.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('INSPIRATION_HOME 指定数据目录，未设置时用系统默认位置', () {
    final tmp = Directory.systemTemp.createTempSync('inspiration-home-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    expect(
      dataDirectory({'INSPIRATION_HOME': tmp.path, 'HOME': '/Users/x'}).path,
      tmp.path,
    );
    final standard = dataDirectory({
      'HOME': '/Users/x',
      'LOCALAPPDATA': r'C:\Users\x\AppData\Local',
    }).path;
    expect(p.basename(standard), 'InspirationInboxNext');
    if (Platform.isMacOS) {
      expect(
        standard,
        '/Users/x/Library/Application Support/InspirationInboxNext',
      );
    }
    expect(
      dataDirectory({
        'INSPIRATION_HOME': '',
        'HOME': '/Users/x',
        'LOCALAPPDATA': r'C:\Users\x\AppData\Local',
      }).path,
      standard,
      reason: '空值等同未设置',
    );
  });

  test('启动检查建库、装使用指南、跑通处理程序，并把结果写进报告', () async {
    final tmp = Directory.systemTemp.createTempSync('inspiration-startup-');
    final library = Library.open(
      Directory(p.join(tmp.path, 'home')),
      desktop: true,
    );
    final model = LibraryModel(library, preview: true);
    addTearDown(() {
      model.dispose();
      library.close();
      tmp.deleteSync(recursive: true);
    });
    final report = File(p.join(tmp.path, 'report', 'startup.json'));

    await model.startupCheck(report, listen: false);

    final json = jsonDecode(report.readAsStringSync()) as Map<String, dynamic>;
    expect(json['library']['ok'], isTrue);
    expect(json['library']['path'], library.root.path);
    expect(json['guide']['ok'], isTrue);
    expect(json['guide']['pages'], greaterThan(0));
    expect(library.search().any((d) => d.folder == '使用指南'), isTrue);
    expect(json['worker']['ok'], isTrue, reason: '${json['worker']}');
    expect(json['worker']['status'], 'ready');
    expect(json['worker']['python'], isNotEmpty);
    // No native host in widget tests: the hotkey is reported, not faked.
    expect(json['hotkey']['ok'], isFalse);
    expect(json['receiver'], {'ok': true, 'skipped': true});
    expect(json['ok'], isFalse);
  });

  group('录键与提示音通道往返', () {
    late Directory tmp;
    late Library library;
    late LibraryModel model;
    late _Host host;
    late File report;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('inspiration-roundtrip-');
      library = Library.open(
        Directory(p.join(tmp.path, 'home')),
        desktop: true,
      );
      model = LibraryModel(library, preview: true);
      host = _Host(model);
      report = File(p.join(tmp.path, 'startup.json'));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(native, host.handle);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, host.platform);
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(native, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      model.dispose();
      library.close();
      tmp.deleteSync(recursive: true);
    });

    Future<Map<String, dynamic>> run() async {
      await model.startupCheck(report, listen: false);
      return jsonDecode(report.readAsStringSync()) as Map<String, dynamic>;
    }

    test('设置新组合、读回、占用时保留原组合，最后恢复默认', () async {
      final json = await run();
      final step = json['hotkeySetting'] as Map<String, dynamic>;
      expect(step['ok'], isTrue, reason: '$step');
      expect(step['initial'], host.standard['label']);
      expect(step['trial'], isNot(host.standard['label']));
      expect(step['taken'], isTrue);
      expect(step['restored'], host.standard['label']);
      if (Platform.isMacOS) expect(host.clipboard, isEmpty);
      expect(host.combo, host.standard);
      expect(host.enabled, isTrue);
      final sets = [
        for (final c in host.calls)
          if (c.method == 'setHotkey') (c.arguments as Map)['combo']['label'],
      ];
      expect(sets.first, step['trial']);
      expect(sets.last, host.standard['label']);
    });

    test('读回的组合不对时报告失败', () async {
      host.ignoreSets = true;
      final json = await run();
      expect(json['hotkeySetting']['ok'], isFalse);
      expect(json['ok'], isFalse);
    });

    test('提示音开关关闭后读回为关，快捷键入库不响，再恢复原值', () async {
      final json = await run();
      final step = json['sound'] as Map<String, dynamic>;
      expect(step['ok'], isTrue, reason: '$step');
      expect(step['initial'], isTrue);
      expect(step['silentWhenOff'], isTrue);
      expect(host.sound, isTrue);
      expect(
        [
          for (final c in host.calls)
            if (c.method == 'setCaptureSound') c.arguments,
        ],
        [true, false, true],
      );
    });

    test('关掉提示音后仍然响时报告失败', () async {
      host.alwaysSound = true;
      final json = await run();
      expect(json['sound']['ok'], isFalse);
    });

    test('剪贴板不是作品链接时快捷键入库不响', () async {
      final json = await run();
      expect(
        json['sound']['silentWithoutLink'],
        isTrue,
        reason: '${json['sound']}',
      );
    });

    test('没入库也响时报告失败', () async {
      host.soundOnFailure = true;
      final json = await run();
      expect(json['sound']['ok'], isFalse);
    });

    test('原生端没有提示音设置时标记为跳过', () async {
      host.noSound = true;
      final json = await run();
      expect(json['sound'], {'ok': true, 'skipped': true});
    });
  });
}

/// A native host that follows the shared hotkey / sound channel protocol.
/// Probes run the real Dart capture on the clipboard, like the Windows host;
/// it plays the sound only when the reply says the link was saved.
class _Host {
  _Host(this.model);
  final LibraryModel model;
  String clipboard = '';
  final calls = <MethodCall>[];
  final standard = <String, Object?>{
    'keyCode': Platform.isMacOS ? 9 : 0x20,
    'modifiers': ['ctrl', 'alt'],
    'label': Platform.isMacOS ? '⌃⌥V' : 'Ctrl+Alt+Space',
  };
  late Map<String, Object?> combo = standard;
  var enabled = true, sound = true;
  var ignoreSets = false, alwaysSound = false, noSound = false;
  var soundOnFailure = false;
  String? blocked;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    final args = call.arguments;
    switch (call.method) {
      case 'hotkeyStatus':
        return {
          'enabled': enabled,
          'combo': combo,
          'defaultCombo': standard,
          'sound': true,
        };
      case 'setHotkey':
        final map = Map<String, Object?>.from(args as Map);
        if (map['enabled'] == false) {
          enabled = false;
          return {'ok': true};
        }
        final next = Map<String, Object?>.from(map['combo'] as Map);
        if (next['label'] == blocked) return {'ok': false, 'reason': 'taken'};
        if (!ignoreSets) combo = next;
        enabled = true;
        return {'ok': true};
      case 'hotkeyBlock':
        blocked =
            (Map<String, Object?>.from(args as Map)['combo'] as Map)['label']
                as String;
        return {'ok': true};
      case 'hotkeyUnblock':
        blocked = null;
        return {'ok': true};
      case 'hotkeyProbe':
        final message = await model.captureFromHotkey(
          Platform.isMacOS ? args as String : clipboard,
        );
        final saved = message.startsWith('已入库') || message.startsWith('已保存');
        return {
          'message': message,
          'sound': (sound && (saved || soundOnFailure)) || alwaysSound,
          'foregroundKept': true,
          'hud': {
            'visible': true,
            'noActivate': true,
            'topmost': true,
            'clickThrough': true,
            'centered': true,
            'nearTop': true,
            'hideAfterMs': 2500,
          },
        };
      case 'hudState':
        return {'visible': false};
      case 'captureSoundEnabled':
        if (noSound) throw MissingPluginException();
        return sound;
      case 'setCaptureSound':
        if (noSound) throw MissingPluginException();
        return sound = args as bool;
    }
    throw MissingPluginException();
  }

  Future<Object?> platform(MethodCall call) async {
    if (call.method == 'Clipboard.setData') {
      clipboard = '${(call.arguments as Map)['text']}';
    } else if (call.method == 'Clipboard.getData') {
      return {'text': clipboard};
    }
    return null;
  }
}
