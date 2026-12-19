part of '../inspiration_core.dart';

// Each base64 chunk is at most 1 MiB. Keep the v1 transport's 4 MiB cap,
// pinned certificate, pair authorization and timeout for every request.
const _chunkSize = 768 * 1024;

class _ImageBuffer {
  final Uint8List bytes;
  int next = 0;
  _ImageBuffer(int size) : bytes = Uint8List(size);

  void append(Json packet) {
    final data = _requiredString(packet, 'data', _chunkSize ~/ 3 * 4);
    final chunk = base64Decode(data);
    if (chunk.length != min(_chunkSize, bytes.length - next)) {
      throw const FormatException('图片分块长度不符。');
    }
    bytes.setRange(next, next + chunk.length, chunk);
    next += chunk.length;
  }
}

extension _ImageSync on Library {
  List<String> _missingImages(Iterable<Document> pages) => {
        for (final d in pages)
          for (final name in _imageNames(d.markdown))
            if (imageFile('$_imagePrefix$name') == null) name,
      }.toList();

  // At most two partially transferred images in memory. A restart loses
  // only incomplete chunks, never a Markdown page or an existing image.
  _ImageBuffer _buffer(String name, Object? size) {
    if (size is! int || size < 1 || size > _maxImage) {
      throw const FormatException('图片大小无效。');
    }
    final current = _imageUploads[name];
    if (current != null && current.bytes.length == size) return current;
    if (_imageUploads.length >= 2)
      _imageUploads.remove(_imageUploads.keys.first);
    return _imageUploads[name] = _ImageBuffer(size);
  }

  bool _receive(String name, _ImageBuffer buffer, Json packet) {
    try {
      buffer.append(packet);
      if (buffer.next < buffer.bytes.length) return false;
      _saveImage(buffer.bytes, expected: name);
      return true;
    } finally {
      if (buffer.next == buffer.bytes.length || buffer.next == 0) {
        _imageUploads.remove(name);
      }
    }
  }

  Json _serveImage(Json request) {
    final id = _requiredString(request, 'id', 64);
    final name = _requiredString(request, 'name', 69);
    final offset = request['offset'];
    if (!_validKey.hasMatch(id) ||
        !_imageName.hasMatch(name) ||
        offset is! int ||
        offset < 0 ||
        offset >= _maxImage ||
        offset % _chunkSize != 0) {
      throw const FormatException('图片请求无效。');
    }
    // No enumeration and no arbitrary paths. Uploads and downloads must
    // refer to an inline image of a document already shared with this peer.
    final doc = get(id);
    if (doc == null ||
        doc.folder == '冲突备份' ||
        !_imageNames(doc.markdown).contains(name)) {
      return {'missing': true};
    }
    final file = imageFile('$_imagePrefix$name');
    if (request.containsKey('data')) {
      if (file != null) return {'stored': true};
      final buffer = _buffer(name, request['size']);
      if (offset == buffer.next && _receive(name, buffer, request)) {
        return {'stored': true};
      }
      return {'next': buffer.next};
    }
    if (file == null) return {'missing': true};
    final reader = file.openSync();
    try {
      final size = reader.lengthSync();
      if (offset >= size || size > _maxImage) throw const FormatException();
      reader.setPositionSync(offset);
      final bytes = reader.readSync(min(_chunkSize, size - offset));
      return {'size': size, 'data': base64Encode(bytes)};
    } finally {
      reader.closeSync();
    }
  }

  Future<void> _transfer(
      Exchange exchange, String id, String name, File? file) async {
    final local = file?.readAsBytesSync();
    int offset = local == null ? _imageUploads[name]?.next ?? 0 : 0;
    // Bounded even if a peer repeatedly reports an obsolete offset.
    for (int i = 0; i < 2 + (_maxImage / _chunkSize).ceil(); i++) {
      final reply = await exchange({
        'op': 'image',
        'v': 1,
        'id': id,
        'name': name,
        'offset': offset,
        if (local != null) ...{
          'size': local.length,
          'data': base64Encode(Uint8List.sublistView(
              local, offset, min(offset + _chunkSize, local.length))),
        },
      });
      if (reply['missing'] == true) return;
      if (local != null) {
        if (reply['stored'] == true) return;
        final next = reply['next'];
        if (next is! int ||
            next == offset ||
            next < 0 ||
            next >= local.length ||
            next % _chunkSize != 0) {
          throw const FormatException('图片发送未确认。');
        }
        offset = next;
      } else {
        final buffer = _buffer(name, reply['size']);
        if (offset != buffer.next) throw const FormatException('图片接收位置无效。');
        if (_receive(name, buffer, reply)) return;
        offset = buffer.next;
      }
    }
    throw const FormatException('图片传输未完成。');
  }

  Future<void> _syncImages(Exchange exchange, Map<String, String> references,
      Set<String> remoteMissing, void Function()? onDocuments) async {
    int count = 0;
    final elapsed = Stopwatch()..start();
    for (final entry in references.entries) {
      final name = entry.key;
      final file = imageFile('$_imagePrefix$name');
      if ((file == null) == remoteMissing.contains(name)) continue;
      if (count == 0) onDocuments?.call();
      await _transfer(exchange, entry.value, name, file);
      // Defer bulk backfills to the next periodic sync. The document and
      // job receipts are already durable, even on a slow connection.
      if (++count >= 24 || elapsed.elapsed.inSeconds >= 6) break;
    }
  }
}
