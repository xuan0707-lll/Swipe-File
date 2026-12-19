import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Interface text uses “” or no quotes, never 「」. This scans string literals
// (not comments) in the Dart, Swift, Kotlin and Windows C++ sources of every client.
const _roots = [
  'lib',
  '../lib/src',
  'ios',
  '../apple',
  'android',
  'windows/runner',
];
const _others = ['.dart', '.kt', '.cpp', '.h'];
const _skip = {'.dart_tool', 'build', 'Pods', '.build', '.gradle', '.symlinks'};

/// Literals that are not interface text, with the reason.
bool _exempt(String path, String literal) =>
    // Link extraction stops at the punctuation platforms put around a URL.
    literal.contains('https?://') ||
    // A share text copied from a platform, used as test input.
    (path.endsWith('CaptureTests.swift') && literal.contains('复制后打开'));

/// String literals with their line numbers. Handles comments, escapes,
/// triple quotes and Swift raw strings; Dart and Kotlin also use '.
List<(int, String)> literals(String source, {required bool swift}) {
  final found = <(int, String)>[];
  var i = 0, line = 1;
  String at(int k) => k < source.length ? source[k] : '';
  bool starts(String s) => source.startsWith(s, i);
  void advance(int n) {
    for (var k = 0; k < n && i < source.length; k++) {
      if (source[i] == '\n') line++;
      i++;
    }
  }

  while (i < source.length) {
    if (starts('//')) {
      while (i < source.length && source[i] != '\n') {
        advance(1);
      }
    } else if (starts('/*')) {
      advance(2);
      while (i < source.length && !starts('*/')) {
        advance(1);
      }
      advance(2);
    } else {
      var hashes = 0;
      if (swift) {
        while (at(i + hashes) == '#') {
          hashes++;
        }
        if (hashes > 0 && at(i + hashes) != '"') hashes = 0;
      }
      final quote = at(i + hashes);
      if (quote == '"' || (!swift && quote == "'")) {
        final raw = hashes > 0 || (!swift && i > 0 && at(i - 1) == 'r');
        final triple = source.startsWith(quote * 3, i + hashes);
        final close = (triple ? quote * 3 : quote) + '#' * hashes;
        final start = line;
        advance(hashes + (triple ? 3 : 1));
        final text = StringBuffer();
        while (i < source.length && !starts(close)) {
          if (!raw && source[i] == '\\') {
            text.write(source[i]);
            advance(1);
          }
          if (!triple && source[i] == '\n') break; // Unterminated; resync.
          text.write(source[i]);
          advance(1);
        }
        advance(close.length);
        found.add((start, text.toString()));
      } else {
        advance(hashes > 0 ? hashes : 1);
      }
    }
  }
  return found;
}

void main() {
  test('源码里的字符串字面量不含「」', () {
    final problems = <String>[];
    var scanned = 0;
    for (final root in _roots) {
      final dir = Directory(root);
      expect(dir.existsSync(), isTrue, reason: root);
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final path = entity.path;
        if (path.split(Platform.pathSeparator).any(_skip.contains)) continue;
        final swift = path.endsWith('.swift');
        if (!swift && !_others.any(path.endsWith)) continue;
        scanned++;
        for (final (line, text) in literals(
          entity.readAsStringSync(),
          swift: swift,
        )) {
          if ((text.contains('「') || text.contains('」')) &&
              !_exempt(path, text)) {
            final snippet = text.length > 60
                ? '${text.substring(0, 60)}…'
                : text;
            problems.add('$path:$line  $snippet');
          }
        }
      }
    }
    expect(scanned, greaterThan(40));
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('扫描器只看字符串，不看注释，并认得各种引号', () {
    const dart = '''
// 注释里的「说明」不算
final a = '一';
final b = "二「x」";
final c = r'\\d「y」';
final d = \'\'\'
多行「z」
\'\'\';
''';
    expect(
      [for (final (_, t) in literals(dart, swift: false)) t],
      ['一', '二「x」', r'\d「y」', '\n多行「z」\n'],
    );
    const swift = r'''
/* 块注释「w」 */
let a = #"原始"「r」"#
let b = "it's「s」"
''';
    expect(
      [for (final (_, t) in literals(swift, swift: true)) t],
      ['原始"「r」', "it's「s」"],
    );
    const cpp = r'''
// Windows 注释里的「c」不算
AppendMenuW(menu, MF_STRING, kMenuOpen, L"打开「t」");
path.find_last_of(L'\\'); const char k = 'I';
''';
    expect(
      [for (final (_, t) in literals(cpp, swift: false)) t],
      ['打开「t」', r'\\', 'I'],
    );
  });
}
