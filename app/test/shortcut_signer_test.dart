import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/shortcut_signer.dart';

const _base = 'com.inspirationinbox.inspirationNext';
const _team = 'A12345678B';
const _request = {'op': 'shortcut', 'team': _team, 'bundle': '$_base.$_team'};
final _signed = [...ascii.encode('AEA1'), ...List.filled(256, 0)];
final _success = {'file': base64Encode(_signed)};

void main() {
  test('仅接受固定动作请求及与签名团队一致的主应用标识', () async {
    var calls = 0;
    final signer = ShortcutSigner.forTesting(
      sign: (_, _) async {
        calls++;
      },
    );
    for (final data in <Map<String, dynamic>>[
      {},
      {'op': 'shortcut', 'team': _team},
      {..._request, 'op': 'sign'},
      {..._request, 'icon': 'wand'},
      {..._request, 'icon': 'app', 'custom': true},
      {..._request, 'file': 'workflow.shortcut'},
      {..._request, 'path': '/tmp/fake'},
      {..._request, 'WFWorkflowActions': []},
      {..._request, 'team': null},
      {..._request, 'team': '123456789\n', 'bundle': _base},
      {..._request, 'team': 'A23456789B\n', 'bundle': _base},
      {..._request, 'team': _team.toLowerCase(), 'bundle': _base},
      {..._request, 'bundle': 1234},
      {..._request, 'bundle': '$_base.Z12345678B'},
      {..._request, 'bundle': '$_base.$_team.Control'},
      {..._request, 'bundle': '$_base/../../user'},
    ]) {
      expect(await signer.respond(data), {'error': 'invalid'}, reason: '$data');
    }
    expect(calls, 0);
  });

  test('未提供系统签名工具时不会请求签名', () async {
    var calls = 0;
    final signer = ShortcutSigner.forTesting(
      supported: false,
      sign: (_, _) async {
        calls++;
      },
    );
    expect(await signer.respond(_request), {'error': 'unsupported'});
    expect(calls, 0);
  });

  // macOS plutil is the real converter. The signing stage is always a fake:
  // these tests never invoke Shortcuts, contact Apple or read user data.
  if (!Platform.isMacOS) return;
  test('系统可解析二进制模板，唯一输入为获取剪贴板的输出，支持两种安装标识', () async {
    final templates = <Map<String, dynamic>>[];
    final directories = <Directory>[];
    final signer = ShortcutSigner.forTesting(
      sign: (input, output) async {
        directories.add(input.parent);
        expect((await input.parent.stat()).mode & 0x3f, 0);
        expect(output.parent.path, input.parent.path);
        expect(output.path.endsWith('存到灵感库.shortcut'), isTrue);
        expect(await output.exists(), false);
        final prefix = await input
            .openRead(0, 8)
            .transform(ascii.decoder)
            .join();
        expect(prefix, 'bplist00');
        final result = await Process.run('/usr/bin/plutil', [
          '-convert',
          'json',
          '-o',
          '-',
          input.path,
        ]);
        expect(result.exitCode, 0);
        templates.add(
          jsonDecode(result.stdout as String) as Map<String, dynamic>,
        );
        await output.writeAsBytes(_signed);
      },
    );
    for (final id in ['$_base.$_team', _base]) {
      expect(await signer.respond({..._request, 'bundle': id}), _success);
      expect(await directories.last.exists(), false);
      // Both legacy and current clients receive a single fixed template.
      expect(
        await signer.respond({..._request, 'bundle': id, 'icon': 'app'}),
        _success,
      );
      expect(
        await signer.respond({..._request, 'bundle': id, 'icon': 'wand-v3'}),
        _success,
      );
      expect(
        await signer.respond({..._request, 'bundle': id, 'icon': 'app-v4'}),
        _success,
      );
      final template = templates.last;
      expect(template['WFWorkflowIcon']['WFWorkflowIconGlyphNumber'], 61440);
      expect(
        template['WFWorkflowIcon']['WFWorkflowIconStartColor'],
        4282601983,
      );
      expect(template['WFWorkflowImportQuestions'], isEmpty);
      final actions = template['WFWorkflowActions'] as List;
      expect(actions, hasLength(2));
      expect(
        actions.first['WFWorkflowActionIdentifier'],
        'is.workflow.actions.getclipboard',
      );
      final from = actions.first['WFWorkflowActionParameters']['UUID'];
      expect(from, matches(RegExp(r'^[A-F0-9-]{36}$')));
      const intent = 'SaveAndSendInspirationIntent';
      expect(actions.last['WFWorkflowActionIdentifier'], '$id.$intent');
      final params = actions.last['WFWorkflowActionParameters'];
      expect(params['UUID'], isNot(from));
      expect(params['AppIntentDescriptor'], {
        'Name': '灵感库',
        'TeamIdentifier': _team,
        'BundleIdentifier': id,
        'AppIntentIdentifier': intent,
      });
      expect(params['text'], {
        'WFSerializationType': 'WFTextTokenString',
        'Value': {
          'string': '\ufffc',
          'attachmentsByRange': {
            '{0, 1}': {
              'Type': 'ActionOutput',
              'OutputUUID': from,
              'OutputName': '剪贴板',
            },
          },
        },
      });
    }
    expect(templates, hasLength(2));
  });

  test('相同请求共享签名，其他身份不会复用正在生成的指令，缓存到期重新生成', () async {
    var now = DateTime.utc(2026);
    var calls = 0;
    final start = Completer<void>(), finish = Completer<void>();
    final signer = ShortcutSigner.forTesting(
      clock: () => now,
      sign: (_, output) async {
        calls++;
        if (calls == 1) {
          start.complete();
          await finish.future;
        }
        await output.writeAsBytes(_signed);
      },
    );
    final a = signer.respond(_request);
    await start.future.timeout(const Duration(seconds: 5));
    final b = signer.respond(_request);
    expect(await signer.respond({..._request, 'bundle': _base}), {
      'error': 'busy',
    });
    finish.complete();
    expect(await a, _success);
    expect(await b, _success);
    expect(await signer.respond(_request), _success);
    expect(calls, 1);
    now = now.add(const Duration(minutes: 21));
    expect(await signer.respond(_request), _success);
    expect(calls, 2);
  });

  test('失败只返回错误类别，清理临时文件，不缓存失败，短时间重复请求有上限', () async {
    var now = DateTime.utc(2026);
    final directories = <Directory>[];
    final signer = ShortcutSigner.forTesting(
      clock: () => now,
      sign: (input, output) async {
        directories.add(input.parent);
        switch (directories.length) {
          case 1:
            throw StateError('must never include ${input.path} in response');
          case 2:
            await output.writeAsString('invalid' * 100);
          case 3:
            await output.writeAsBytes([
              ..._signed,
              ...List.filled(128 * 1024, 0),
            ]);
          case 4:
            await Link(output.path).create(input.path);
          default:
            await output.writeAsBytes(_signed);
        }
      },
    );
    for (var i = 0; i < 4; i++) {
      expect(await signer.respond(_request), {'error': 'failed'});
      expect(await directories.last.exists(), false);
    }
    expect(await signer.respond(_request), {'error': 'busy'});
    expect(directories, hasLength(4));
    now = now.add(const Duration(minutes: 1));
    expect(await signer.respond(_request), _success);
    expect(directories, hasLength(5));
  });
}
