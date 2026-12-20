import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:inspiration_core/inspiration_core.dart';
import 'package:path/path.dart' as p;

/// Setup only. No clipboard, document, credentials or pending captures are
/// included in a template request. iOS reviews the archive before adding it.
class CaptureShortcut {
  CaptureShortcut(this._support, this._channel, this._request);

  final Directory _support;
  final MethodChannel _channel;
  final SyncHandler _request;
  static const _base = 'com.inspirationinbox.inspirationNext';
  static const _limit = 128 * 1024;

  static bool _archive(Uint8List bytes) =>
      bytes.length >= 64 &&
      bytes.length <= _limit &&
      String.fromCharCodes(bytes, 0, 4) == 'AEA1';

  // Only cache in this installation's private Application Support, never in
  // the synced library. Reopening an import sheet must also work offline.
  Future<Uint8List?> _cached(File cache) async {
    try {
      if (await FileSystemEntity.type(cache.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await cache.length() > _limit + 32)
        return null;
      final data = await cache.readAsBytes();
      if (data.length <= 32) return null;
      final bytes = Uint8List.sublistView(data, 32);
      if (!_archive(bytes) ||
          sha256.convert(bytes) != Digest(data.sublist(0, 32))) {
        return null;
      }
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  Future<Uint8List> prepare() async {
    final identity = await _channel.invokeMapMethod<String, String>(
      'shortcutIdentity',
    );
    final team = identity?['team'], bundle = identity?['bundle'];
    if (team == null ||
        team.length != 10 ||
        !RegExp(r'^[A-Z0-9]{10}$').hasMatch(team) ||
        (bundle != _base && bundle != '$_base.$team')) {
      throw StateError('未能识别当前安装的灵感库，请检查 iPhone 安装版本。');
    }
    final key = sha256.convert(utf8.encode('$team/$bundle'));
    // v3 forced a wand on the Dynamic Island. Never reuse that archive.
    final cache = File(p.join(_support.path, 'capture-shortcut-v4-$key'));
    final existing = await _cached(cache);
    if (existing != null) return existing;
    final Map<String, dynamic> result;
    try {
      result = await _request({
        'op': 'shortcut',
        // An older Mac rejects extra fields instead of returning a stale template.
        'icon': 'app-v4',
        'team': team,
        'bundle': bundle,
      });
    } on InboxTransportException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        throw StateError('配对已失效，请重新连接自己的电脑。');
      }
      throw StateError('电脑端未能提供快捷指令，请确认两端均已更新后重试。');
    }
    switch (result['error']) {
      case 'unsupported':
        throw StateError(
          'Windows 无法签名快捷指令。请在 iPhone 的“快捷指令”中新建“存到灵感库”，依次添加“获取剪贴板”和“灵感库”，并将“分享文本”设为剪贴板输出，或使用已添加的指令。',
        );
      case 'busy':
        throw StateError('Mac 正在处理其他请求，请稍后再试。');
      case 'failed':
        throw StateError('签名未完成，请确认 Mac 已联网且已安装“快捷指令”，然后重试。');
      case 'invalid':
        throw StateError('请先更新 Mac 上的灵感库，再重新添加后台收藏快捷指令。');
    }
    const invalid = '未收到有效的快捷指令文件，请更新电脑端后重试。';
    final file = result['file'];
    if (result.length != 1 ||
        file is! String ||
        file.length > ((_limit + 2) ~/ 3) * 4) {
      throw StateError(invalid);
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(file);
    } on FormatException {
      throw StateError(invalid);
    }
    if (!_archive(bytes)) throw StateError(invalid);
    try {
      final staging = await _support.createTemp('shortcut-');
      try {
        final tmp = File(p.join(staging.path, 'download'));
        await tmp.writeAsBytes([
          ...sha256.convert(bytes).bytes,
          ...bytes,
        ], flush: true);
        await tmp.rename(cache.path);
      } finally {
        await staging.delete(recursive: true);
      }
    } on FileSystemException {
      // A cache failure need not prevent the first handoff.
    }
    return bytes;
  }

  Future<String> present(
    Uint8List bytes, {
    bool export = false,
    void Function()? onOpened,
  }) async {
    final status = await _channel.invokeMethod<String>(
      export ? 'exportCaptureShortcut' : 'openCaptureShortcut',
      bytes,
    );
    if (status == 'opened' && !export) onOpened?.call();
    return switch (status) {
      'opened' => '请在系统页面确认添加“存到灵感库”。若已有同名指令，无需替换。',
      'choose' => '请选择“快捷指令”打开文件，并确认添加。',
      'export' => '保存后在“文件”中打开“存到灵感库.shortcut”，确认添加。',
      _ => throw StateError('无法打开导入页面，请将指令存到“文件”后打开。'),
    };
  }
}
