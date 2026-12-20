import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

typedef _Identity = (String, String);
typedef _Sign = Future<void> Function(File input, File output);

/// Called only by the authenticated phone transport, after a user taps Add.
/// The phone can supply its installation identity, never a workflow or path.
class ShortcutSigner {
  ShortcutSigner()
    : _supported = Platform.isMacOS,
      _clock = DateTime.now,
      _signForTest = null;

  ShortcutSigner.forTesting({
    required _Sign sign,
    DateTime Function() clock = DateTime.now,
    bool supported = true,
  }) : _signForTest = sign,
       _clock = clock,
       _supported = supported;

  static const _base = 'com.inspirationinbox.inspirationNext';
  static const _maxBytes = 128 * 1024;
  final bool _supported;
  final DateTime Function() _clock;
  final _Sign? _signForTest;
  final _cache = <_Identity, ({DateTime expiry, String file})>{};
  final _starts = <DateTime>[];
  _Identity? _active;
  Future<Map<String, dynamic>>? _pending;

  Future<Map<String, dynamic>> respond(Map<String, dynamic> data) async {
    final team = data['team'], bundle = data['bundle'];
    // Accept legacy clients, but never let the request customize the icon.
    const revisions = {'app', 'wand-v3', 'app-v4'};
    final fields = revisions.contains(data['icon']) ? 4 : 3;
    if (data.length != fields ||
        data['op'] != 'shortcut' ||
        team is! String ||
        team.length != 10 ||
        !RegExp(r'^[A-Z0-9]{10}$').hasMatch(team) ||
        bundle is! String ||
        (bundle != _base && bundle != '$_base.$team')) {
      return {'error': 'invalid'};
    }
    if (!_supported) return {'error': 'unsupported'};
    final key = (team, bundle);
    final now = _clock();
    _cache.removeWhere((_, value) => !now.isBefore(value.expiry));
    final cached = _cache[key];
    if (cached != null) return {'file': cached.file};
    if (_active == key) return _pending!;
    _starts.removeWhere(
      (time) => now.difference(time) >= const Duration(minutes: 1),
    );
    if (_active != null || _starts.length >= 4) return {'error': 'busy'};
    _starts.add(now);
    _active = key;
    try {
      return await (_pending = _create(key));
    } finally {
      _pending = null;
      _active = null;
    }
  }

  Future<Map<String, dynamic>> _create(_Identity key) async {
    try {
      final file = await _generate(key);
      if (_cache.length >= 4) _cache.remove(_cache.keys.first);
      _cache[key] = (
        expiry: _clock().add(const Duration(minutes: 20)),
        file: file,
      );
      return {'file': file};
    } catch (_) {
      // System tool errors can include local paths and account information.
      return {'error': 'failed'};
    }
  }

  Future<String> _generate(_Identity key) async {
    // Share a single deadline across all commands. Never launch a shell or
    // retain signer's diagnostic output. The transport times out at 15 seconds.
    final watch = Stopwatch()..start();
    Duration remaining() => const Duration(seconds: 12) - watch.elapsed;
    Future<String> run(
      String path,
      List<String> args, {
      bool read = false,
    }) async {
      if (remaining() <= Duration.zero) throw TimeoutException('shortcut');
      final child = await Process.start(path, args);
      try {
        final result = await Future.wait<Object?>([
          child.exitCode,
          if (read)
            child.stdout.transform(utf8.decoder).join()
          else
            child.stdout.drain<void>(),
          child.stderr.drain<void>(),
          child.stdin.close(),
        ]).timeout(remaining());
        if (result.first != 0) throw const FormatException();
        return read ? (result[1] as String).trim() : '';
      } on TimeoutException {
        child.kill(ProcessSignal.sigkill);
        rethrow;
      }
    }

    final version = await run('/usr/bin/plutil', [
      '-extract',
      'CFBundleVersion',
      'raw',
      '-o',
      '-',
      '/System/Applications/Shortcuts.app/Contents/Info.plist',
    ], read: true);
    if (!RegExp(r'^[0-9.]{1,64}$').hasMatch(version))
      throw const FormatException();
    // createTemp uses a private mkdtemp directory on macOS.
    final dir = await Directory.systemTemp.createTemp('swipe-shortcut-');
    try {
      if ((await dir.stat()).mode & 0x3f != 0)
        throw const FileSystemException();
      final json = File(p.join(dir.path, 'template.json'));
      final input = File(p.join(dir.path, '存到灵感库.unsigned.shortcut'));
      final output = File(p.join(dir.path, '存到灵感库.shortcut'));
      await json.writeAsString(jsonEncode(_template(key, version)));
      await run('/usr/bin/plutil', [
        '-convert',
        'binary1',
        '-o',
        input.path,
        json.path,
      ]);
      final fake = _signForTest;
      if (fake == null) {
        await run('/usr/bin/shortcuts', [
          'sign',
          '--mode',
          'anyone',
          '--input',
          input.path,
          '--output',
          output.path,
        ]);
      } else {
        await fake(input, output).timeout(remaining());
      }
      if (await FileSystemEntity.type(output.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await output.length() > _maxBytes)
        throw const FormatException();
      final bytes = await output.readAsBytes();
      if (bytes.length < 64 ||
          bytes.length > _maxBytes ||
          String.fromCharCodes(bytes, 0, 4) != 'AEA1') {
        throw const FormatException();
      }
      return base64Encode(bytes);
    } finally {
      await dir.delete(recursive: true);
    }
  }

  static String _uuid() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    return [
      for (var i = 0; i < bytes.length; i++) ...[
        if (i == 4 || i == 6 || i == 8 || i == 10) '-',
        bytes[i].toRadixString(16).padLeft(2, '0'),
      ],
    ].join().toUpperCase();
  }

  // Match tool/ios/shortcut/draft.py. The only input to the background
  // intent is the preceding Get Clipboard action's output, evaluated on iOS.
  static Map<String, dynamic> _template(_Identity key, String version) {
    final (team, bundle) = key;
    const intent = 'SaveAndSendInspirationIntent';
    final clipboard = _uuid();
    return {
      'WFWorkflowClientVersion': version,
      'WFWorkflowMinimumClientVersion': 900,
      'WFWorkflowMinimumClientVersionString': '900',
      'WFWorkflowIcon': {
        'WFWorkflowIconStartColor': 4282601983,
        // Use the action's app icon in Shortcuts. The separate native
        // ControlWidget owns the wand, never the background workflow.
        'WFWorkflowIconGlyphNumber': 61440,
      },
      'WFWorkflowTypes': [],
      'WFQuickActionSurfaces': [],
      'WFWorkflowInputContentItemClasses': [],
      'WFWorkflowOutputContentItemClasses': [],
      'WFWorkflowImportQuestions': [],
      'WFWorkflowHasShortcutInputVariables': false,
      'WFWorkflowHasOutputFallback': false,
      'WFWorkflowActions': [
        {
          'WFWorkflowActionIdentifier': 'is.workflow.actions.getclipboard',
          'WFWorkflowActionParameters': {'UUID': clipboard},
        },
        {
          'WFWorkflowActionIdentifier': '$bundle.$intent',
          'WFWorkflowActionParameters': {
            'UUID': _uuid(),
            'AppIntentDescriptor': {
              'TeamIdentifier': team,
              'BundleIdentifier': bundle,
              'Name': '灵感库',
              'AppIntentIdentifier': intent,
            },
            'text': {
              'WFSerializationType': 'WFTextTokenString',
              'Value': {
                'string': '\ufffc',
                'attachmentsByRange': {
                  '{0, 1}': {
                    'Type': 'ActionOutput',
                    'OutputUUID': clipboard,
                    'OutputName': '剪贴板',
                  },
                },
              },
            },
          },
        },
      ],
    };
  }
}
