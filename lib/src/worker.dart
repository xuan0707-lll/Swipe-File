part of '../inspiration_core.dart';

typedef Processor = Future<Json> Function(Capture item);

class LocalWorker {
  final String script, python;
  final bool fixture;
  final String? mediaRoot;
  final void Function(Capture item, String stage)? onProgress;
  const LocalWorker(this.script,
      {this.python = 'python3',
      this.fixture = false,
      this.mediaRoot,
      this.onProgress});
  Future<Json> call(Capture item) => _run(item);

  /// The transcript goes to the local interpreter only, never to the platform.
  Future<Json> enrich(Document d) {
    final shared = d.field('原分享链接');
    return _run(
        Capture.fromShare(shared.isEmpty ? d.field('来源') : shared,
            note: d.annotation),
        transcript: d.text);
  }

  Future<Json> analyze(Document doc, String kind) {
    if (kind == 'digest') {
      final caption = doc.field('内容类型') == '图文'
          ? doc.markdown
                  .split('## ${NoteFormat.name('caption')}\n')
                  .skip(1)
                  .firstOrNull
                  ?.split('\n## ')
                  .first ??
              ''
          : '';
      return _run(null,
          mode: 'digest',
          transcript: '$caption\n${doc.text}'.trim(),
          original: doc.field('原视频标题'));
    }
    final short = doc.field('原分享链接');
    return _run(Capture.fromShare(short.isEmpty ? doc.field('来源') : short),
        mode: 'visual',
        intent: String.fromCharCodes(doc.annotation.runes.take(2000)));
  }

  Future<Json> _run(Capture? item,
      {String? transcript,
      String? mode,
      String? intent,
      String? original}) async {
    final proc = await Process.start(
        python,
        [
          '-B',
          p.absolute(script),
          if (fixture) '--fixture',
          if (mode != null) '--$mode' else if (transcript != null) '--enrich'
        ],
        environment: {
          'PYTHONIOENCODING': 'utf-8',
          if (onProgress != null) 'INSPIRATION_PROGRESS': '1',
          if (mediaRoot != null) 'INSPIRATION_MEDIA_ROOT': mediaRoot!,
        },
        workingDirectory: p.dirname(p.absolute(script)));
    final output = proc.stdout.transform(utf8.decoder).join();
    final errors = proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
      if (item == null) return;
      final segment =
          RegExp(r'^step:whisper:(\d{1,2}):(\d{1,2})$').firstMatch(line);
      if (segment != null) {
        onProgress?.call(item, '正在转写 · 第 ${segment[1]} / ${segment[2]} 段');
        return;
      }
      final label = const {
        'step:metadata': '正在读取作品信息',
        'step:images': '正在识别图文',
        'step:article': '正在读取文章正文',
        'step:subtitles': '正在查找字幕',
        'step:speech': '正在提取音频并转写',
        'step:digest': '正在整理概要和大纲',
        'step:cover': '正在识别封面',
        'step:visual': '正在读取画面',
      }[line];
      if (label != null) onProgress?.call(item, label);
    });
    proc.stdin.add(utf8.encode(jsonEncode({
      if (item != null) 'url': item.url,
      if (item != null) 'note': intent ?? item.note,
      if (original != null) 'original': original,
      if (transcript != null) 'transcript': transcript
    })));
    await proc.stdin.close();
    final result = await proc.exitCode.timeout(
        Duration(minutes: Platform.isWindows ? 210 : 45), onTimeout: () {
      proc.kill();
      return -1;
    });
    await errors;
    final body = await output;
    if (result != 0) throw const ProcessException('转写进程未能完成', []);
    return jsonDecode(body) as Json;
  }
}

/// Desktop workers claim different document keys. A killed process leaves its job queued.
extension Processing on Library {
  String _withCover(Json outcome) {
    var text = _requiredString(outcome, 'markdown', _maxMd);
    final referenced = _imageNames(text).toSet();
    final saved = <String>{};
    if (outcome['cover'] != null) {
      try {
        final bytes = base64Decode(_requiredString(outcome, 'cover', 3000000));
        final name = _imageKey(bytes);
        if (referenced.contains(name)) {
          storeImage(bytes);
          saved.add(name);
        }
      } on FormatException {
        // Keep recognized text even if an optional cover fails validation.
      } on FileSystemException {
        // A missing image must not force a second transcription.
      }
      if (saved.isEmpty) {
        text = text.replaceAll(
            RegExp('!\\[(?:${NoteFormat.coverLabels.map(RegExp.escape).join('|')})'
                r'\]\(\.\./附件/[a-f0-9]{64}\.(?:jpg|png|webp|gif)\)'),
            '');
      }
    }
    final extras = outcome['images'];
    if (extras is Map) {
      var count = 0;
      for (final entry in extras.entries) {
        if (count++ >= 50) break;
        final expected = entry.key;
        final raw = entry.value;
        if (expected is! String ||
            !_imageName.hasMatch(expected) ||
            !referenced.contains(expected) ||
            saved.contains(expected) ||
            raw is! String ||
            raw.length > 3000000) {
          continue;
        }
        try {
          final bytes = base64Decode(raw);
          if (_imageKey(bytes) != expected) continue;
          storeImage(bytes);
          saved.add(expected);
        } on FormatException {
          // Drop only the failed attachment; keep the note body intact.
        } on FileSystemException {
          // Keep the note body even if writing one optional image fails.
        }
      }
      // Strip inline tags whose image bytes failed validation or were omitted.
      final missing = referenced.difference(saved);
      for (final name in missing) {
        if (imageFile('$_imagePrefix$name') != null) continue;
        text = text.replaceAll(
            RegExp(r'!\[[^\]\r\n]{0,512}\]\(\.\./附件/' +
                RegExp.escape(name) +
                r'\)\n*'),
            '');
      }
    }
    return text;
  }

  /// Add missing sections without touching a custom title, text or attachment.
  Document fillMissing(Document original, Json outcome) {
    if (!desktop || outcome['status'] != 'ready') {
      throw StateError(
          outcome['message'] is String ? outcome['message'] : '未取回可用资料。');
    }
    if (get(original.id)?.revision != original.revision) {
      throw StateError('文案已有修改，请刷新后再补齐。');
    }
    final fresh = _withCover(outcome);
    final heading = RegExp(r'^##[ \t]+([^\r\n]+)', multiLine: true);
    final existing =
        heading.allMatches(original.markdown).map((m) => m[1]!.trim()).toSet();
    final titles = heading.allMatches(fresh).toList();
    final add = <String>[];
    for (int i = 0; i < titles.length; i++) {
      final key = titles[i][1]!.trim();
      if (!NoteFormat.fillable.contains(key) || !existing.add(key)) continue;
      final end = i + 1 < titles.length ? titles[i + 1].start : fresh.length;
      add.add(fresh.substring(titles[i].start, end).trimRight());
    }
    // The cover has no heading of its own; it sits right after front matter.
    final coverLine = RegExp(
        '^!\\[(?:${NoteFormat.coverLabels.map(RegExp.escape).join('|')})\\]'
        r'\([^)\n]+\)[ \t]*$',
        multiLine: true);
    final cover = coverLine.firstMatch(fresh)?[0];
    var text = original.markdown.trimRight();
    if (cover != null && !coverLine.hasMatch(text)) {
      final meta =
          RegExp(r'^---\r?\n[\s\S]*?\r?\n---\r?\n').firstMatch(text)?.end ?? 0;
      final rest = text.substring(meta).trimLeft();
      text = '${text.substring(0, meta)}${meta > 0 ? '\n' : ''}$cover\n\n$rest';
    } else if (add.isEmpty) {
      throw StateError('未发现新的可补充资料，原文已保留。');
    }
    return edit(original.id, original.revision, original.title,
        add.isEmpty ? '$text\n' : '$text\n\n${add.join('\n\n')}\n');
  }

  // A re-run is scoped to these headings. Leave the source, raw transcript,
  // manual notes and any unrelated sections byte-for-byte intact.
  Document applyAnalysis(Document basis, String kind, Json result) {
    final latest = get(basis.id);
    if (latest == null || latest.revision != basis.revision) {
      throw StateError('整理期间文案有修改，请按新内容重试。');
    }
    if (result['status'] != 'ready') {
      throw StateError(result['message'] as String? ?? '电脑没能完成整理，请重试。');
    }
    final body = _requiredString(result, 'markdown', _maxMd).trim();
    final digest = kind == 'digest';
    final summary = NoteFormat.name('summary'),
        outline = NoteFormat.name('outline'),
        visual = NoteFormat.name('visual');
    final target =
        digest ? {summary, outline, ...NoteFormat.retiredDigest} : {visual};
    if (digest
        ? (!body.startsWith('## $summary\n') ||
            !body.contains('\n## $outline\n'))
        : !body.startsWith('## $visual\n')) {
      throw StateError('内容不完整，请重试。');
    }
    final source = latest.markdown.replaceAll('\r\n', '\n');
    final headings =
        RegExp(r'^##[ \t]+(.+)$', multiLine: true).allMatches(source).toList();
    final buffer = StringBuffer();
    var start = 0;
    var added = false;
    for (var i = 0; i < headings.length; i++) {
      final h = headings[i];
      if (!target.contains(h[1]!.trim())) continue;
      buffer.write(source.substring(start, h.start));
      if (!added) buffer.write('$body\n\n');
      added = true;
      start = i + 1 < headings.length ? headings[i + 1].start : source.length;
    }
    buffer.write(source.substring(start));
    if (!added) buffer.write('\n\n$body\n');
    var value = buffer.toString();
    var title = latest.title;
    if (digest && title == '未命名' && latest.field('标题来源') == '待概括') {
      title = _requiredString(result, 'title', 1024);
      value = value.replaceFirst('标题来源: "待概括"', '标题来源: "正文概括"');
    }
    return edit(latest.id, latest.revision, title, value);
  }

  Future<bool> processNext(Processor processor) async {
    if (!desktop) throw StateError('转写只在电脑端执行。');
    final exclude = _processingKeys.isEmpty
        ? ''
        : ' AND doc NOT IN (' +
            List.filled(_processingKeys.length, '?').join(',') +
            ')';
    final jobs = _db.select(
        "SELECT * FROM jobs WHERE phase IN ('queued','retry') AND typeof(doc)='text' AND typeof(id)='text' AND coalesce(next,0)<=? AND coalesce(tries,0)<5 $exclude ORDER BY CASE WHEN phase='queued' THEN 0 ELSE 1 END,stamp,id LIMIT 1",
        [DateTime.now().millisecondsSinceEpoch, ..._processingKeys]);
    if (jobs.isEmpty) return false;
    final row = jobs.first;
    final key = row['doc'] as String;
    _processingKeys.add(key);
    String reason = '本机转写未完成，请检查模型或稍后重试。';
    try {
      final item = Capture.fromJson(jsonDecode(row['payload']));
      if (item.id != row['id'] || item.key != key) {
        throw const FormatException('收藏内容与编号不匹配。');
      }
      var before = get(item.key);
      if (before == null) {
        Json? result;
        try {
          result = await processor(item);
        } catch (_) {
          if (phase(item.id) != 'discarded' && get(item.key) == null) rethrow;
        }
        if (phase(item.id) == 'discarded') return true;
        before = get(item.key);
        if (before == null) {
          final outcome = result!;
          if (outcome['status'] != 'ready') {
            if (outcome['message'] is String) reason = outcome['message'];
            throw StateError(reason);
          }
          var title = _requiredString(outcome, 'title', 1024);
          var text = _withCover(outcome);
          if (_captureTitle(title, text) case (final name, final source)) {
            title = name;
            text = text.replaceFirst('标题来源: "待概括"', '标题来源: "$source"');
          }
          if (text.trim().isEmpty || plainCopy(text).isEmpty)
            throw const FormatException('没有文案');
          _store(item.key, title, destinationFor(_header(text, '平台') ?? ''),
              text, null);
        }
      }
      if (before != null &&
          item.note.trim().isNotEmpty &&
          !before.markdown.contains('\n${item.note.trim()}\n')) {
        final note = item.note.trim().replaceAllMapped(
            RegExp(r'^##[ \t]+', multiLine: true), (m) => '\\${m[0]}');
        final full = before.markdown.replaceAll('\r\n', '\n');
        final marker = RegExp(
                '^## (?:${NoteFormat.pattern(['remark'])})[ \\t]*\\n',
                multiLine: true)
            .firstMatch(full);
        final updated = marker == null
            ? '${full.trimRight()}\n\n## ${NoteFormat.name('remark')}\n\n$note\n'
            : full.replaceRange(marker.end, marker.end, '\n$note\n');
        edit(item.key, before.revision, before.title, updated);
      }
      if (requestsVisual(item.note) &&
          (before == null ||
              !before.annotation.contains(item.note) &&
                  !before.markdown
                      .contains('\n## ${NoteFormat.name('visual')}\n'))) {
        requestAnalysis(key, 'visual', force: true);
      }
      _db.execute(
          "UPDATE jobs SET phase='ready',error='' WHERE id=?", [item.id]);
      // A fresh submission of a previously failed link also resolves its older
      // receipts. Let each one pass through the annotation-only path once.
      _db.execute(
          "UPDATE jobs SET phase='queued',error='',tries=0,next=0 WHERE doc=? AND phase='retry'",
          [key]);
    } catch (_) {
      final n = (row['tries'] is int ? row['tries'] as int : 0) + 1;
      final when = DateTime.now()
          .add(Duration(seconds: 10 * (1 << (n.clamp(1, 5) - 1))));
      _db.execute(
          "UPDATE jobs SET phase='retry',error=?,tries=?,next=? WHERE id=? AND phase!='discarded'",
          [reason, n, when.millisecondsSinceEpoch, row['id']]);
    } finally {
      _processingKeys.remove(key);
    }
    return true;
  }
}

/// Explicit language about visuals in the user's own annotation only.
bool requestsVisual(String note) {
  for (final line in note.split(RegExp(r'[。！？\n；]'))) {
    if (RegExp(r'不(?:用|必|要|需要|想)|别(?:看|读|分析)|仅(?:需|要)|只要(?:口播|文案)')
        .hasMatch(line)) continue;
    if (RegExp(
            r'读画面|画面|构图|运镜|镜头|转场|机位|配色|分镜|色调|景别|拍摄手法|视觉效果|画风|镜头语言|开场设计|开头设计|动效|字幕样式|\d{1,3}:[0-5]\d\s*(?:[-–—~～]|到|至)\s*\d{1,3}:[0-5]\d')
        .hasMatch(line)) return true;
  }
  return false;
}
