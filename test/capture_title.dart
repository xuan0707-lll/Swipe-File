import 'dart:convert';
import 'dart:io';

import 'package:inspiration_core/inspiration_core.dart';

void check(bool ok, String reason) {
  if (!ok) throw StateError(reason);
  print('PASS $reason');
}

// Exercise the phone queue, packaging worker (no model, no network), on-disk
// title and return sync together. Don't inject the expected name in the UI.
Future<void> main() async {
  final root = Directory.systemTemp.createTempSync('phone-title-');
  final pc = Library.open(Directory(root.path + '/pc'), desktop: true);
  final phone = Library.open(Directory(root.path + '/phone'), desktop: false);
  try {
    const name = '在家录制vlog怎么布光';
    const caption = '$name #拍摄 #vlog#布光#镜头 https://v.douyin.com/test/';
    final data =
        jsonDecode(File('worker/fixtures/subtitles.json').readAsStringSync());
    data['title'] = '';
    data['description'] = caption;
    final fixture = File(root.path + '/clip.json')
      ..writeAsStringSync(jsonEncode(data));
    final item = Capture.fromShare('复制链接 https://v.douyin.com/example/ 打开抖音',
        note: '备注不能用作标题');
    phone.enqueue(item);
    await phone.sync(pc.serve);
    final worker = await Process.start(
        Platform.isWindows ? 'python' : 'python3',
        ['-B', 'worker/process.py', '--fixture', fixture.path]);
    worker.stdin.write(jsonEncode({'url': item.url, 'note': item.note}));
    await worker.stdin.close();
    final result =
        jsonDecode(await worker.stdout.transform(utf8.decoder).join());
    if (await worker.exitCode != 0 || result['status'] != 'ready')
      throw StateError('fixture failed');
    await pc.processNext((_) async => result);
    await phone.sync(pc.serve);
    final saved = pc.get(item.key)!;
    check(
        saved.title == name &&
            saved.field('标题') == name &&
            saved.path.contains(name),
        '电脑文件名和文案标题均取发布文案，去掉话题和链接');
    check(
        saved.field('标题来源') == '发布文案' &&
            saved.field('原视频标题').isEmpty &&
            saved.markdown.contains(caption) &&
            saved.annotation == item.note,
        '保留发布文案、备注和原标题字段，不伪造作者原题');
    check(phone.get(item.key)?.title == name && phone.pending.isEmpty,
        '安卓快捷收藏经电脑处理后同步回正确标题');
    phone.edit(
        item.key, phone.get(item.key)!.revision, '自己改过的标题', saved.markdown);
    await phone.sync(pc.serve);
    await phone.sync(pc.serve);
    check(
        pc.get(item.key)!.title == '自己改过的标题' &&
            phone.get(item.key)!.title == '自己改过的标题',
        '再次同步不覆盖手改标题');
    final ocrItem = Capture.fromShare(
      'https://www.xiaohongshu.com/explore/ocr-only-title-check',
    );
    pc.enqueue(ocrItem);
    await pc.processNext((_) async => {
          'status': 'ready',
          'platform': 'xiaohongshu',
          'kind': 'note',
          'url': ocrItem.url,
          'canonical_url': ocrItem.url,
          'title': '未命名',
          'title_source': '待概括',
          'markdown':
              '---\n标题来源: 待概括\n---\n\n## 图片文字（OCR）\n\n### 第 1 张\n\n窗边布光的三个实用技巧',
        });
    final ocrDoc = pc.get(ocrItem.key)!;
    check(
        ocrDoc.title == '窗边布光的三个实用技巧' &&
            ocrDoc.displayTitle == '窗边布光的三个实用技巧',
        '图文识别标题跳过“第 1 张”小标题');
  } finally {
    phone.close();
    pc.close();
    root.deleteSync(recursive: true);
  }
}
