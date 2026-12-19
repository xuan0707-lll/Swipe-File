part of 'screens.dart';

// The editor has three fields. Keep front matter out of the editable body and
// reserve a level-two section for the remark. Other headings remain editable.
// For a captured note the cover image is shown in the header and known
// sections are displayed in the shared order. Opening never rewrites the file;
// the new order is written only when the user saves an edit.
class _NoteText {
  final String meta, title, remark, body, cover;
  const _NoteText(
    this.meta,
    this.title,
    this.remark,
    this.body, [
    this.cover = '',
  ]);

  /// Relative path of the cover image, or empty.
  String get coverPath => _coverLine.firstMatch(cover)?[2] ?? '';

  static final _header = RegExp(r'^---\n[\s\S]*?\n---\n\n?');
  static final _remark = RegExp(
    '^##[ \\t]+(?:${NoteFormat.pattern(['remark'])})[ \\t]*\\n'
    r'([\s\S]*?)(?=^##[ \t]+|(?![\s\S]))',
    multiLine: true,
  );
  static final _anyHeading = RegExp(r'^##[ \t]+(.+?)[ \t]*$', multiLine: true);
  static final _coverLine = RegExp(
    '^!\\[(${NoteFormat.coverLabels.map(RegExp.escape).join('|')})\\]'
    r'\(((?:\.\./)*附件/[0-9a-f]{64}\.(?:jpg|png|webp|gif))\)[ \t]*(?:\n[ \t]*)*',
    multiLine: true,
  );
  static final _legacyHint = RegExp(
    r'^> (?:按原帖图片顺序识别，个别文字可能有误。|本机模型整理，细节请核对原文。|根据原文摘录。)[ \t]*(?:\n\n?|(?![\s\S]))',
    multiLine: true,
  );
  static final _escapedHeading = RegExp(r'^\\(##[ \t]+)', multiLine: true);
  static final _heading = RegExp(r'^(##[ \t]+)', multiLine: true);
  factory _NoteText.from(Entry entry) {
    final raw = entry.markdown.replaceAll('\r\n', '\n');
    final meta = _header.firstMatch(raw)?[0] ?? '';
    var content = raw.substring(meta.length);
    var cover = '';
    final section = _remark.firstMatch(content);
    String remark = '';
    if (section != null) {
      remark = section[1]!.trim().replaceAllMapped(
        _escapedHeading,
        (m) => m[1]!,
      );
      content = content.replaceRange(section.start, section.end, '');
    }
    // These exact sentences came from the legacy writer. Never strip arbitrary
    // blockquotes in notes composed by the user.
    if (entry.url.isNotEmpty) {
      content = content
          .replaceAllMapped(_anyHeading, (m) {
            final name = NoteFormat.canonical(m[1]!);
            return name == null || name == m[1] ? m[0]! : '## $name';
          })
          .replaceAll(_legacyHint, '');
      final image = _coverLine.firstMatch(content);
      if (image != null) {
        cover = '![${image[1]}](${image[2]})';
        content = content.replaceRange(image.start, image.end, '');
      }
      content = _ordered(content);
    }
    return _NoteText(meta, entry.title, remark, content, cover);
  }

  /// Notes before 0.4 had a cover title section. It is hidden on screen and
  /// left out when the user next saves an edit.
  static final _coverTitle = RegExp(
    '^##[ \\t]+(?:${NoteFormat.pattern(['cover_title'])})[ \\t]*\$',
    multiLine: true,
  );
  static bool hasCoverTitle(Entry entry) =>
      entry.url.isNotEmpty && _coverTitle.hasMatch(entry.markdown);

  // Stable sort of level-two sections by the shared order. An unknown section
  // stays after the known section it followed; text before any heading stays
  // first. The cover title section is dropped.
  static String _ordered(String content) {
    final heads = _anyHeading.allMatches(content).toList();
    if (heads.isEmpty) return content;
    final order = NoteFormat.order;
    final parts = <(int, int, String)>[];
    var rank = -1;
    for (var i = 0; i < heads.length; i++) {
      final end = i + 1 < heads.length ? heads[i + 1].start : content.length;
      final chunk = content.substring(heads[i].start, end);
      final id = NoteFormat.idOf(heads[i][1]!);
      if (id != null) rank = order.indexOf(id);
      if (id == 'cover_title') continue;
      parts.add((rank, i, chunk.trimRight()));
    }
    final sorted = [...parts]
      ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    final lead = content.substring(0, heads.first.start);
    final text = sorted.map((e) => e.$3).join('\n\n');
    final original = parts.map((e) => e.$3).join('\n\n');
    // Keep the exact bytes (including trailing whitespace) when nothing moves.
    if (text == original && parts.length == heads.length) return content;
    return '$lead$text\n';
  }

  String get markdown {
    final head = cover.isEmpty ? meta : '$meta$cover\n\n';
    if (remark.trim().isEmpty) return head + body;
    final value = remark.trim().replaceAllMapped(_heading, (m) => '\\${m[1]}');
    final section = '## ${NoteFormat.name('remark')}\n\n$value\n\n';
    // A free-form note need not begin with a heading. Place the reserved
    // section last in that case so its content can never swallow the body.
    if (body.trim().isNotEmpty &&
        !RegExp(r'^(?:[ \t]*\n)*##[ \t]+').hasMatch(body)) {
      final gap = body.endsWith('\n\n')
          ? ''
          : body.endsWith('\n')
          ? '\n'
          : '\n\n';
      return '$head$body$gap$section';
    }
    return '$head$section$body';
  }
}

// Merge an independent edit (e.g. a newly generated summary) into an open
// draft only if the changed ranges don't overlap. Keep both versions otherwise.
String? _mergedText(String base, String here, String there) {
  if (here == there || there == base) return here;
  if (here == base) return there;
  ({int start, int end, String text}) change(String value) {
    int left = 0, right = 0;
    while (left < base.length &&
        left < value.length &&
        base.codeUnitAt(left) == value.codeUnitAt(left)) {
      left++;
    }
    while (right < base.length - left &&
        right < value.length - left &&
        base.codeUnitAt(base.length - 1 - right) ==
            value.codeUnitAt(value.length - 1 - right)) {
      right++;
    }
    return (
      start: left,
      end: base.length - right,
      text: value.substring(left, value.length - right),
    );
  }

  final local = change(here), remote = change(there);
  if (local.start == remote.start) return null;
  final (first, last) = local.start < remote.start
      ? (local, remote)
      : (remote, local);
  if (first.end > last.start) return null;
  return base
      .replaceRange(last.start, last.end, last.text)
      .replaceRange(first.start, first.end, first.text);
}

// The full Markdown stays in the editing value. Styling spans never change
// UTF-16 offsets. The composing range is underlined, including a Chinese IME.
class _MarkdownController extends TextEditingController {
  final LibraryModel model;
  _MarkdownController(this.model, String text) : super(text: text);

  static final _line = RegExp(
    r'^(#{1,6}[ \t]+|>[ \t]?|[-*+][ \t]+|\d+\.[ \t]+)?([^\n]*)(\n|$)',
    multiLine: true,
  );
  static final _syntax = RegExp(
    r'!\[([^\]\n]{0,512})\]\(((?:\.\./)*附件/[0-9a-f]{64}\.(?:jpg|png|webp|gif))\)'
    r'|(\*\*|__|`|\*|~~)([^\n]+?)\3'
    r'|(?<!!)\[([^\]\n]{1,1024})\]\((https?://[^\s)]+)\)'
    r'|<!-- inspiration-reference:[0-9a-f]+ -->',
  );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <InlineSpan>[];
    final cursor = withComposing && selection.isCollapsed
        ? selection.extentOffset
        : -1;
    final composing = value.composing;
    final compose =
        withComposing && value.isComposingRangeValid && !composing.isCollapsed;
    const invisible = TextStyle(
      color: Colors.transparent,
      fontSize: .001,
      letterSpacing: 0,
      wordSpacing: 0,
    );
    const marker = TextStyle(color: _slate, fontWeight: FontWeight.w400);
    void emit(int a, int b, [TextStyle? extra]) {
      if (a >= b) return;
      if (compose && composing.start < b && a < composing.end) {
        final start = composing.start.clamp(a, b);
        final end = composing.end.clamp(a, b);
        if (a < start)
          spans.add(TextSpan(text: text.substring(a, start), style: extra));
        spans.add(
          TextSpan(
            text: text.substring(start, end),
            style: (extra ?? const TextStyle()).copyWith(
              decoration: TextDecoration.underline,
            ),
          ),
        );
        if (end < b)
          spans.add(TextSpan(text: text.substring(end, b), style: extra));
      } else {
        spans.add(TextSpan(text: text.substring(a, b), style: extra));
      }
    }

    String? fence;
    for (final row in _line.allMatches(text)) {
      if (row.start == row.end) continue;
      final leader = row[1] ?? '';
      final content = row[2]!;
      final start = row.start + leader.length;
      final stop = start + content.length;
      final active = row.start <= cursor && cursor <= stop;
      if (fence != null ||
          content.startsWith('```') ||
          content.startsWith('~~~')) {
        if (fence == null) {
          fence = content.substring(0, 3);
        } else if (content.startsWith(fence)) {
          fence = null;
        }
        emit(
          row.start,
          row.end,
          const TextStyle(color: _slate, fontSize: 14, fontFamily: 'monospace'),
        );
        continue;
      }
      final heading = leader.startsWith('#');
      final tone = heading
          ? TextStyle(
              fontSize: leader.trim().length == 1
                  ? 19
                  : leader.trim().length == 2
                  ? 17
                  : 16,
              fontWeight: FontWeight.w600,
            )
          : leader.startsWith('>')
          ? const TextStyle(color: _slate)
          : null;
      emit(row.start, start, heading && !active ? invisible : marker);
      int current = start;
      for (final match in _syntax.allMatches(content)) {
        final a = start + match.start, b = start + match.end;
        if (a < current) continue;
        emit(current, a, tone);
        final editing = cursor > a && cursor < b;
        final syntax = editing ? marker : invisible;
        if (match[1] != null) {
          if (editing) {
            emit(a, b, const TextStyle(color: _slate, fontSize: 13));
          } else {
            final alt = match[1]!;
            // A WidgetSpan occupies exactly one UTF-16 unit. Keep the rest of
            // the source in the tree so selection and undo remain native.
            spans.add(
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: _Illustration(
                  model,
                  match[2]!,
                  alt,
                  cover: NoteFormat.coverLabels.contains(alt),
                ),
              ),
            );
            emit(a + 1, b, invisible);
          }
        } else if (match[3] != null) {
          final tag = match[3]!;
          final extra = switch (tag) {
            '*' => const TextStyle(fontStyle: FontStyle.italic),
            '`' => const TextStyle(
              backgroundColor: Color(0xfff1f1ef),
              color: _slate,
            ),
            '~~' => const TextStyle(decoration: TextDecoration.lineThrough),
            _ => const TextStyle(fontWeight: FontWeight.w600),
          };
          emit(a, a + tag.length, syntax);
          emit(a + tag.length, b - tag.length, tone?.merge(extra) ?? extra);
          emit(b - tag.length, b, syntax);
        } else if (match[5] != null) {
          final labelEnd = a + 1 + match[5]!.length;
          emit(a, a + 1, syntax);
          emit(
            a + 1,
            labelEnd,
            const TextStyle(
              color: _accentText,
              decoration: TextDecoration.underline,
            ),
          );
          emit(labelEnd, b, syntax);
        } else {
          emit(a, b, syntax);
        }
        current = b;
      }
      emit(current, stop, tone);
      emit(stop, row.end);
    }
    return TextSpan(style: style, children: spans);
  }
}

class _Illustration extends StatelessWidget {
  final LibraryModel model;
  final String relative, alt;
  final bool cover;
  const _Illustration(
    this.model,
    this.relative,
    this.alt, {
    this.cover = false,
  });

  @override
  Widget build(BuildContext context) {
    final file = model.imageFile(relative);
    final name = alt.isEmpty ? '图片' : alt;
    Widget unavailable(String hint) => Row(
      children: [
        const Icon(CupertinoIcons.photo, size: 18, color: _slate),
        const SizedBox(width: 8),
        Flexible(
          child: Text('$name · $hint', style: _type(14, color: _slate)),
        ),
      ],
    );
    if (file == null)
      return unavailable(relative.contains('附件/') ? '本机暂无图片' : '仅显示库内图片');
    Widget image({bool zoom = false}) => Image.file(
      file,
      semanticLabel: name,
      fit: BoxFit.contain,
      cacheWidth: zoom
          ? null
          : cover
          ? 720
          : 1280,
      errorBuilder: (_, _, _) => unavailable('图片无法打开'),
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: cover ? 0 : 6),
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        alignment: Alignment.centerLeft,
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: () async {
              _imagePreviews++;
              try {
                await showDialog<void>(
                  context: context,
                  builder: (ctx) => Dialog.fullscreen(
                    backgroundColor: Colors.black,
                    child: SafeArea(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          InteractiveViewer(
                            maxScale: 6,
                            child: image(zoom: true),
                          ),
                          Positioned(
                            right: 12,
                            top: 12,
                            child: IconButton.filled(
                              tooltip: '关闭图片',
                              onPressed: () => Navigator.pop(ctx),
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.black54,
                              ),
                              icon: const Icon(
                                CupertinoIcons.xmark,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              } finally {
                _imagePreviews--;
              }
            },
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: cover ? 192 : 480),
                child: image(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
