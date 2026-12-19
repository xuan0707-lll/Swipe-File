import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:inspiration_next/browser_bridge.dart';
import 'package:inspiration_next/controller.dart';
import 'package:sqlite3/sqlite3.dart';

class _LoopbackOnly extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const dy = 'https://www.douyin.com/video/123';
  const bili = 'https://www.bilibili.com/video/BV1xx411c7mD';
  const xhs = 'https://www.xiaohongshu.com/explore/abc123';
  late Directory root;
  late Library library;
  late LibraryModel model;

  void open({bool desktop = true, Processor? processor}) {
    root = Directory.systemTemp.createTempSync('inspiration-browser-');
    library = Library.open(root, desktop: desktop);
    model = LibraryModel(
      library,
      preview: processor == null,
      processor: processor,
    );
    addTearDown(() {
      model.dispose();
      library.close();
      root.deleteSync(recursive: true);
    });
  }

  List<String> submit(List<String> urls) {
    final results = model.importBrowserLinks(urls)['results'] as List;
    expect(results, hasLength(urls.length));
    for (final r in results) {
      expect(r.keys, unorderedEquals(['status', 'message']));
      expect(r['message'], isNotEmpty);
    }
    return [for (final r in results) r['status'] as String];
  }

  test('一条损坏的任务不阻塞刷新、查重和批量收藏', () {
    open();
    expect(submit([dy, bili]), ['added', 'added']);
    final db = sqlite3.open('${root.path}/state.sqlite');
    try {
      db.execute("UPDATE jobs SET payload='{' WHERE payload LIKE '%douyin%'");
      db.execute(
        "UPDATE jobs SET tries=NULL, phase='retry' WHERE payload LIKE '%bilibili%'",
      );
      model.refresh();
      expect(submit([bili, xhs]), ['pending', 'added']);
      expect(db.select("SELECT id FROM jobs WHERE payload='{'"), hasLength(1));
    } finally {
      db.dispose();
    }
  });

  List<String> pendingUrls() => [
    for (final r in library.pending.reversed)
      Capture.fromJson(jsonDecode(r['payload'])).url,
  ];

  test('保留读取所需的参数，重复收藏不再排队，分集分别排队', () {
    open();
    const token = 'xsec_token=a%2Bb%3D&xsec_source=pc_collect';
    expect(
      submit([
        'https://www.douyin.com/discover?from=homepage&modal_id=123',
        '$dy?source=1#comments',
        'https://m.bilibili.com/video/BV1xx411c7mD/?p=2&share=123#frame',
        '$bili?p=2',
        '$bili?p=1',
        bili,
        'https://www.xiaohongshu.com/search_result/ABC123?extra=no&$token',
        '$xhs?xsec_token=other',
        'https://www.douyin.com/note/456/',
      ]),
      [
        'added',
        'pending',
        'added',
        'pending',
        'added',
        'pending',
        'added',
        'pending',
        'added',
      ],
    );
    expect(pendingUrls(), [
      dy,
      '$bili?p=2',
      '$bili?p=1',
      '$xhs?$token',
      'https://www.douyin.com/note/456',
    ]);
  });

  test('拒绝非作品页、端口、伪装主机、含糊参数及分享文字，保留其他有效项', () {
    open();
    final invalid = [
      '',
      '打开 $dy',
      'https://douyin.com/',
      'https://douyin.com/?modal_id=123x',
      'https://douyin.com/?modal_id=123&modal_id=456',
      'http://www.douyin.com/video/123',
      'https://www.douyin.com:443/video/123',
      'https://www.douyin.com:9000/video/1',
      'https://name:pass@www.douyin.com/video/2',
      'https://@www.douyin.com/video/3',
      'https://www.douyin.com.fake.org/video/4',
      'https://x.douyin.com/video/5',
      'https://v.douyin.com/xyz/',
      'https://www.bilibili.com/video/',
      '$bili?p=-2',
      '$bili?p=2&p=3',
      'https://www.bilibili.com/a/../video/BV123',
      '$bili?foo=bad\n',
      'https://www.xiaohongshu.com/user/profile/abc123',
      '$xhs?xsec_token=1&xsec_token=2',
      '$xhs?xsec_token=${'a' * 4097}',
    ];
    expect(submit([...invalid, '$dy/']), [
      ...List.filled(invalid.length, 'invalid'),
      'added',
    ]);
    expect(pendingUrls(), [dy]);
  });

  test('相同出处的不同作品用个人页作品 ID 区分，用户主页不入库', () {
    open();
    const user = 'https://www.xiaohongshu.com/user/profile/1234';
    expect(submit([user, '$user/abc123', '$user/def', xhs]), [
      'invalid',
      'added',
      'added',
      'pending',
    ]);
    expect(pendingUrls(), [xhs, 'https://www.xiaohongshu.com/explore/def']);
  });

  test('旧文案、待处理和失败重试按作品去重，保留原批注及每个分集', () {
    open();
    library.create(
      '笔记',
      '---\n来源: "https://www.xiaohongshu.com/discovery/item/abc123"\n---\n\n内容',
    );
    library.create('分集', '---\n原分享链接: "$bili?p=3&share=q"\n---\n\n内容');
    final original = Capture.fromShare('$dy/?foo=bar', note: '原始批注');
    library.enqueue(original);
    expect(submit([xhs, '$bili?p=3', dy, '$bili?p=4']), [
      'exists',
      'exists',
      'pending',
      'added',
    ]);
    final db = sqlite3.open('${root.path}/state.sqlite');
    try {
      db.execute("UPDATE jobs SET phase='retry',tries=3 WHERE id=?", [
        original.id,
      ]);
      expect(submit([dy]), ['pending']);
      db.execute("UPDATE jobs SET tries=5 WHERE id=?", [original.id]);
      expect(submit([dy]), ['failed']);
    } finally {
      db.dispose();
    }
    final row = library.pending.singleWhere((r) => r['id'] == original.id);
    expect(Capture.fromJson(jsonDecode(row['payload'])).note, '原始批注');
    expect(library.pending, hasLength(2));
    library.deletePending(original.id);
    expect(submit([dy]), ['added']);
  });

  test('批次限制在写入前生效，满批只刷新一次并按传入次序入库', () {
    open();
    final urls = List.generate(
      100,
      (i) => 'https://www.douyin.com/video/${i + 1}',
    );
    var updates = 0;
    model.addListener(() => updates++);
    expect(() => submit([...urls, dy]), throwsArgumentError);
    expect(submit([]), isEmpty);
    expect(library.pending, isEmpty);
    expect(submit(urls), everyElement('added'));
    expect(pendingUrls(), urls);
    expect(submit(urls), everyElement('pending'));
    expect(updates, 1);
  });

  test('单条写入失败只报告该条失败，后续条目继续入库', () {
    open();
    final db = sqlite3.open('${root.path}/state.sqlite');
    try {
      db.execute(
        "CREATE TRIGGER blocked BEFORE INSERT ON jobs "
        "WHEN NEW.payload LIKE '%douyin.com%' BEGIN SELECT RAISE(ABORT,'test'); END;",
      );
      expect(submit([bili, dy, xhs]), ['added', 'error', 'added']);
      expect(pendingUrls(), [bili, xhs]);
    } finally {
      db.dispose();
    }
  });

  test('桌面确认后自动串行处理，处理中的重发不会重复转写', () async {
    final started = <String>[];
    final release = Completer<void>();
    final finished = Completer<void>();
    open(
      processor: (entry) async {
        started.add(entry.url);
        await release.future;
        return {
          'status': 'ready',
          'title': entry.url.split('/').last,
          'markdown': '---\n来源: "${entry.url}"\n---\n\n## 视频文案转写\n\n离线测试内容。',
        };
      },
    );
    model.addListener(() {
      if (!finished.isCompleted &&
          library.pending.isEmpty &&
          library.search().length == 3) {
        finished.complete();
      }
    });
    expect(submit([bili, dy, xhs]), ['added', 'added', 'added']);
    expect(started, [bili]);
    expect(submit([bili, dy]), ['pending', 'pending']);
    release.complete();
    await finished.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);
    expect(started, [bili, dy, xhs]);
    expect(submit([bili, dy, xhs]), ['exists', 'exists', 'exists']);
  });

  test('配对后经本机 HTTP 入库，电脑重开后待处理仍按原顺序，重发不新增', () async {
    open();
    const id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    BrowserBridge bind() =>
        BrowserBridge(root, model.importBrowserLinks, extensionId: id, port: 0);
    var bridge = bind();
    final client = HttpOverrides.runWithHttpOverrides(
      () => HttpClient(),
      _LoopbackOnly(),
    )..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await bridge.close();
    });

    Future<Map<String, dynamic>> send(
      String path,
      Map data, {
      String? token,
    }) async {
      final request = await client.post('127.0.0.1', bridge.port, '/v1/$path');
      request.headers.set('origin', 'chrome-extension://$id');
      if (token != null) request.headers.set('authorization', 'Bearer $token');
      request.headers.contentType = ContentType.json;
      final bytes = utf8.encode(jsonEncode(data));
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      expect(response.statusCode, 200);
      return jsonDecode(await response.transform(utf8.decoder).join());
    }

    final auth = await send('pair', {'code': await bridge.issueCode()});
    const batch = {
      'urls': [dy, 'https://www.bilibili.com/', xhs, bili],
    };
    Future<List<String>> replay() async {
      final data = await send('capture', batch, token: auth['token']);
      return [for (final row in data['results']) row['status']];
    }

    expect(await replay(), ['added', 'invalid', 'added', 'added']);
    await bridge.close();
    model.dispose();
    library.close();
    library = Library.open(root, desktop: true);
    model = LibraryModel(library, preview: true);
    bridge = bind();
    await bridge.restore();
    expect(pendingUrls(), [dy, xhs, bili]);
    expect(await replay(), ['pending', 'invalid', 'pending', 'pending']);
    expect(library.pending, hasLength(3));
  });

  test('手机文案库不能用网页导入写入', () {
    open(desktop: false);
    expect(submit([dy]), ['error']);
    expect(library.pending, isEmpty);
  });
}
