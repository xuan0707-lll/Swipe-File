part of 'controller.dart';

/// `--startup-check=<report>`: a GUI process has no reliable stdout, so the
/// packaged app proves it is usable by writing a JSON report and exiting.
const _probeShare = '复制打开 https://www.bilibili.com/video/BV1xx411c7mD 看看';

extension StartupCheck on LibraryModel {
  Future<Map<String, dynamic>> startupCheck(
    File report, {
    bool listen = true,
  }) async {
    final result = <String, dynamic>{};
    Future<void> step(
      String name,
      Future<Map<String, dynamic>> Function() run,
    ) async {
      try {
        result[name] = {'ok': true, ...await run()};
      } catch (e) {
        result[name] = {'ok': false, 'error': '$e'};
      }
    }

    await step('library', () async {
      library.refresh();
      return {
        'path': library.root.path,
        'documents': library.documents.path,
        'executable': Platform.resolvedExecutable,
        'version': appVersion,
      };
    });
    await step('guide', () async {
      installGuide();
      final pages = library.search().where((d) => d.folder == '使用指南').length;
      if (pages == 0) throw StateError('没有装入使用指南');
      return {'pages': pages};
    });
    await step('worker', () async {
      final worker = _worker();
      final out = await LocalWorker(
        worker.script,
        python: worker.python,
        fixture: true,
      ).call(Capture.fromShare('https://www.bilibili.com/video/BV1xx411c7mD'));
      if (out['status'] != 'ready') throw StateError('处理程序返回 $out');
      return {
        'status': out['status'],
        'python': worker.python,
        'script': worker.script,
      };
    });
    await step('hotkey', () async {
      final status = await native.invokeMapMethod<String, dynamic>(
        'hotkeyStatus',
      );
      if (status?['enabled'] != true) throw StateError('快捷键未注册：$status');
      if (status!['sound'] != true) throw StateError('缺少提示音文件');
      // Run the real shortcut path once: clipboard → Dart → banner and sound.
      native.setMethodCallHandler((call) async {
        if (call.method == 'hotkeyCapture') {
          return captureFromHotkey(call.arguments as String? ?? '');
        }
        return null;
      });
      final probe = await _captureProbe(_probeShare);
      final hud = Map<String, dynamic>.from(probe['hud'] as Map);
      final shown = {
        for (final k in ['visible', 'noActivate', 'topmost', 'clickThrough'])
          k: hud[k],
        'centered': hud['centered'],
        'nearTop': hud['nearTop'],
      };
      if (!'${probe['message']}'.startsWith('已入库') ||
          probe['sound'] != true ||
          probe['foregroundKept'] != true ||
          shown.values.any((v) => v != true) ||
          hud['hideAfterMs'] != 2500) {
        throw StateError('快捷键收藏未按预期完成：$probe');
      }
      await Future<void>.delayed(const Duration(milliseconds: 2900));
      final later = await native.invokeMapMethod<String, dynamic>('hudState');
      if (later?['visible'] != false) throw StateError('提示条 2.5 秒后未消失');
      return {...status, 'probe': probe, 'hiddenAfter2500ms': true};
    });
    await step('hotkeySetting', _hotkeyRoundTrip);
    await step('sound', _soundRoundTrip);
    if (listen) {
      await step('receiver', () async {
        await _listen();
        final server = _server!;
        final info = <String, dynamic>{
          'address': server.address.address,
          'port': server.port,
        };
        if (Platform.isWindows) {
          await step('discovery', _discoveryCheck);
          info['background'] = await _closeToTrayCheck();
        }
        await _stop();
        if (Platform.isWindows) {
          final after = await _native('backgroundState');
          if (after['receiving'] != false || after['tray'] != false) {
            throw StateError('关闭接收后仍留在通知区域：$after');
          }
        }
        return info;
      });
    } else {
      result['receiver'] = {'ok': true, 'skipped': true};
    }
    result['ok'] = result.values.every((v) => v is Map && v['ok'] == true);
    report.parent.createSync(recursive: true);
    report.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(result),
      flush: true,
    );
    return result;
  }

  // The macOS host reads a private pasteboard during the startup check.
  Future<Map<String, dynamic>> _captureProbe(String share) async {
    if (Platform.isMacOS) return _call('hotkeyProbe', share);
    await Clipboard.setData(ClipboardData(text: share));
    return _call('hotkeyProbe');
  }

  Future<Map<String, dynamic>> _call(String method, [Object? args]) async =>
      Map<String, dynamic>.from(
        (await native.invokeMapMethod<String, dynamic>(method, args)) ??
            const {},
      );

  // The recorder's channel: set a new combination, read it back, try one
  // that another program holds, then restore the default.
  Future<Map<String, dynamic>> _hotkeyRoundTrip() async {
    String label(Map<String, dynamic> status) =>
        '${(status['combo'] as Map?)?['label']}';
    Map<String, Object> combo(int mac, int windows, String key) => {
      'keyCode': Platform.isMacOS ? mac : windows,
      'modifiers': ['ctrl', 'alt', 'shift'],
      'label': Platform.isMacOS ? '⌃⌥⇧$key' : 'Ctrl+Alt+Shift+$key',
    };
    final before = await _call('hotkeyStatus');
    final standard = Map<String, Object?>.from(before['defaultCombo'] as Map);
    final trial = combo(40, 0x4B, 'K'), held = combo(38, 0x4A, 'J');

    final set = await _call('setHotkey', {'combo': trial});
    final after = await _call('hotkeyStatus');
    if (set['ok'] != true ||
        after['enabled'] != true ||
        label(after) != trial['label']) {
      throw StateError('新组合未生效：$set $after');
    }

    Object taken = 'skipped';
    try {
      await _call('hotkeyBlock', {'combo': held});
      try {
        final reply = await _call('setHotkey', {'combo': held});
        final kept = await _call('hotkeyStatus');
        if (reply['ok'] != false ||
            reply['reason'] != 'taken' ||
            kept['enabled'] != true ||
            label(kept) != trial['label']) {
          throw StateError('占用的组合未保留原组合：$reply $kept');
        }
        taken = true;
      } finally {
        await _call('hotkeyUnblock');
      }
    } on MissingPluginException {
      // Hosts without the diagnostics probe.
    }

    final reset = await _call('setHotkey', {'combo': standard});
    final restored = await _call('hotkeyStatus');
    if (reset['ok'] != true ||
        restored['enabled'] != true ||
        label(restored) != standard['label']) {
      throw StateError('未能恢复默认组合：$reset $restored');
    }
    return {
      'initial': label(before),
      'trial': trial['label'],
      'taken': taken,
      'restored': label(restored),
    };
  }

  // The sound switch: off is read back and keeps the shortcut silent; the
  // original value is restored. With the sound on, a capture that saved
  // nothing stays silent too (design/sounds/earcon-cases.json).
  Future<Map<String, dynamic>> _soundRoundTrip() async {
    final bool initial;
    try {
      initial = await native.invokeMethod<bool>('captureSoundEnabled') ?? false;
    } on MissingPluginException {
      return {'skipped': true};
    }
    try {
      await native.invokeMethod<bool>('setCaptureSound', true);
      final miss = await _captureProbe('今天天气不错');
      final saved = RegExp('^已(入库|保存)').hasMatch('${miss['message']}');
      if (saved || miss['sound'] != false) {
        throw StateError('没有入库时仍有声音：$miss');
      }
      final off = await native.invokeMethod<bool>('setCaptureSound', false);
      final read = await native.invokeMethod<bool>('captureSoundEnabled');
      if (off != false || read != false) {
        throw StateError('提示音未能关闭：$off $read');
      }
      final probe = await _captureProbe(_probeShare);
      if (!'${probe['message']}'.startsWith('已入库') || probe['sound'] != false) {
        throw StateError('关闭提示音后快捷键入库仍有声音：$probe');
      }
    } finally {
      await native.invokeMethod<bool>('setCaptureSound', initial);
    }
    final back = await native.invokeMethod<bool>('captureSoundEnabled');
    if (back != initial) throw StateError('提示音未能恢复：$back');
    return {
      'initial': initial,
      'silentWithoutLink': true,
      'silentWhenOff': true,
    };
  }

  Future<Map<String, dynamic>> _native(String method) async =>
      Map<String, dynamic>.from(
        (await native.invokeMapMethod<String, dynamic>(method)) ?? const {},
      );

  // DNS-SD: the record registered by advertise is visible to a browser.
  Future<Map<String, dynamic>> _discoveryCheck() async {
    var state = await _native('backgroundState');
    for (var i = 0; i < 50 && state['registerStatus'] == 997; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      state = await _native('backgroundState');
    }
    final expected = 'Inbox-${_server!.fingerprint.substring(0, 20)}';
    if (state['registerStatus'] != 0 || state['service'] != expected) {
      throw StateError('局域网发现未注册：$state');
    }
    final browse = await _native('discoveryProbe');
    if (browse['found'] != true) throw StateError('未能发现自己的广播：$browse');
    return {
      'service': expected,
      'type': '_inspire-inbox._tcp.local',
      ...browse,
    };
  }

  // Closing while receiving hides to the notification area; the tray menu
  // item「打开灵感库」shows the window again.
  Future<Map<String, dynamic>> _closeToTrayCheck() async {
    final receiving = await _native('backgroundState');
    final closed = await _native('closeProbe');
    final opened = await _native('trayOpenProbe');
    if (receiving['receiving'] != true ||
        receiving['tray'] != true ||
        closed['visible'] != false ||
        closed['tray'] != true ||
        opened['visible'] != true) {
      throw StateError('关窗驻留未按预期：$receiving $closed $opened');
    }
    return {'closedToTray': true, 'reopened': true};
  }
}
