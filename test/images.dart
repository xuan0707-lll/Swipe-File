import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
  print('PASS $message');
}

void reject(void Function() action) {
  try {
    action();
  } on FormatException {
    return;
  } on FileSystemException {
    return;
  }
  throw StateError('本应拒绝此操作。');
}

Future<void> main(List<String> arguments) async {
  final root = Directory.systemTemp.createTempSync('inspiration-image-test-');
  final desktop =
      Library.open(Directory(p.join(root.path, 'desk')), desktop: true);
  final phoneDir = Directory(p.join(root.path, 'phone'));
  final docs = Directory(p.join(root.path, 'Documents'));
  Library openPhone() =>
      Library.open(phoneDir, desktop: false, documentParent: docs);
  var phone = openPhone();
  InboxServer? server;
  try {
    Exchange send = desktop.serve;
    if (arguments.contains('--https')) {
      final key = File(p.join(root.path, 'key.pem'));
      final cert = File(p.join(root.path, 'cert.pem'));
      final result = await Process.run('openssl', [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-days',
        '1',
        '-subj',
        '/CN=localhost',
        '-keyout',
        key.path,
        '-out',
        cert.path,
      ]);
      if (result.exitCode != 0) throw StateError('测试证书生成失败。');
      server = await InboxServer.start(
          certificatePem: cert, privateKeyPem: key, onSync: desktop.serve);
      send = (await InboxClient.pair(server.issuePairingCode())).sync;
    }
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    final gif =
        base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
    final webp = base64Decode(
        'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA');
    // A JPEG marker stream up through SOF0 to test dimension extraction.
    final jpg = [255, 216, 255, 224, 0, 3, 1, 255, 192, 0, 8, 8, 0, 1, 0, 1, 3];
    final cover = desktop.storeImage(png);
    check(
        cover == '../附件/${sha256.convert(png)}.png' &&
            desktop.storeImage(png) == cover &&
            desktop.storeImage(gif).endsWith('.gif') &&
            desktop.storeImage(webp).endsWith('.webp') &&
            desktop.storeImage(jpg).endsWith('.jpg'),
        '识别图片类型并按内容去重');
    reject(() => desktop.storeImage(utf8.encode('<svg><script/></svg>')));
    reject(() => desktop.storeImage(Uint8List(8 * 1024 * 1024 + 1)));
    reject(() => desktop.storeImage([...png]..[16] = 0xff));
    for (final bad in [
      desktop.imageFile(cover)!.path,
      '../../receiver.pem',
      '../附件/../../receiver.key',
      '$cover\n',
      'https://example.com/$cover'
    ]) {
      if (desktop.imageFile(bad) != null) throw StateError('接受了越界路径');
    }
    final page =
        desktop.create('视频', '![视频封面]($cover)\n\n## 视频口播全文\n\n今天的天气。\n');
    final hidden = desktop.create('私有', '![私有]($cover)', folder: '冲突备份');
    final name = p.posix.basename(cover);
    final request = {
      'v': 1,
      'op': 'image',
      'id': hidden,
      'name': name,
      'offset': 0
    };
    check(
        (await send(request))['missing'] == true &&
            (await send({
                  ...request,
                  'id': page,
                  'name': p.posix.basename(desktop.storeImage(gif))
                }))['missing'] ==
                true &&
            (await send({'v': 1, 'op': 'page', 'id': hidden}))['missing'] ==
                true,
        '拒绝未引用的图片和冲突备份');
    check(!(await send({'v': 1, 'op': 'list'})).containsKey('images'),
        '旧手机使用纯文字协议');
    await phone.sync((data) {
      if (data['op'] == 'image') throw StateError('向旧设备请求了图片。');
      return send({...data}..remove('images'));
    });
    check(phone.get(page)!.text == '今天的天气。' && phone.imageFile(cover) == null,
        '旧桌面端照常同步完整文案');
    final initial = await phone.sync(send);
    check(
        initial.pulled == 0 &&
            phone.imageFile(cover)!.lengthSync() == png.length &&
            p.isWithin(docs.path, phone.imageFile(cover)!.path),
        '升级后无需修改文案即可取回封面');

    const size = 8 * 1024 * 1024;
    // Opaque trailing padding exercises the full transfer limit.
    final large = Uint8List(size)..setAll(0, png);
    final added = phone.storeImage(large);
    final old = phone.get(page)!;
    phone.edit(page, old.revision, '新标题', '${old.markdown}\n![手动插图]($added)\n');
    int attempts = 0;
    try {
      await phone.sync((data) async {
        final result = await send(data);
        if (data['op'] == 'image' && ++attempts == 2) {
          throw const SocketException('lost ack');
        }
        return result;
      });
    } on SocketException {
      check(
          desktop.get(page)?.title == '新标题' && desktop.imageFile(added) == null,
          '上传中断仍能读到编辑后的文案，不暴露半张图片');
    }
    int packets = 0;
    await phone.sync((data) {
      if (data['op'] == 'image') packets++;
      return send(data);
    });
    check(
        attempts == 2 &&
            packets == 10 &&
            desktop.imageFile(added)!.lengthSync() == size,
        '8 MiB 手机插图分块续传并校验完整内容');
    phone.imageFile(added)!.deleteSync();
    int reads = 0;
    bool deliveredText = false;
    try {
      await phone.sync((data) async {
        if (data['op'] == 'image' && ++reads == 3)
          throw const SocketException('offline');
        return send(data);
      }, onDocuments: () => deliveredText = true);
    } on SocketException {
      check(deliveredText && phone.imageFile(added) == null, '正文先到，下载中断可恢复');
    }
    int? resume;
    await phone.sync((data) {
      if (data['op'] == 'image') resume ??= data['offset'];
      return send(data);
    });
    check(
        resume == 2 * 768 * 1024 &&
            phone.imageFile(added)!.lengthSync() == size,
        '下载从已验证的进度恢复');
    phone.close();
    phone = openPhone();
    int remaining = 0;
    await phone.sync((data) {
      if (data['op'] != 'list') remaining++;
      return send(data);
    });
    check(remaining == 0, '重启后双方都有的图文不重复传输');

    final local = phone.imageFile(cover)!;
    local.writeAsBytesSync(gif);
    check(phone.imageFile(cover) == null, '拒绝散列不一致的本地文件');
    bool rejected = false;
    try {
      await phone.sync((data) async {
        final result = await send(data);
        if (data['op'] == 'image')
          result['data'] = base64Encode([...png]..[40] ^= 1);
        return result;
      });
    } on FormatException {
      rejected = true;
    }
    check(rejected && phone.imageFile(cover) == null, '传输中内容被修改时不保存');
    await phone.sync(send);
    check(
        phone.imageFile(cover)!.lengthSync() == png.length &&
            local.parent.listSync().any((e) => e.path.endsWith('.bak')),
        '修复损坏图片并保留旧副本');
    if (!Platform.isWindows) {
      local.deleteSync();
      final outside = File(p.join(root.path, 'outside'))..writeAsBytesSync(png);
      Link(local.path).createSync(outside.path);
      reject(() => phone.storeImage(png));
      check(
          phone.imageFile(cover) == null && outside.lengthSync() == png.length,
          '拒绝符号链接读取和覆盖');
    }
  } finally {
    await server?.close();
    phone.close();
    desktop.close();
    root.deleteSync(recursive: true);
  }
}
