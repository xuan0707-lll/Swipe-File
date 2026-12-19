part of '../inspiration_core.dart';

const _maxImage = 8 * 1024 * 1024;
const _imagePrefix = '../附件/';
const _imagePattern = r'[0-9a-f]{64}\.(?:jpg|png|webp|gif)';
final _imageName = RegExp('^$_imagePattern\$');
final _inlineImage = RegExp(
    r'(!\[[^\]\r\n]{0,512}\]\()(?:\.\./){0,16}附件/(' + _imagePattern + r')\)');
final _relativeImage = RegExp(r'^(?:\.\./){0,16}附件/(' + _imagePattern + r')$');

String _atDepth(String markdown, int depth) {
  if (!markdown.contains('附件/')) return markdown;
  final prefix = '../' * depth;
  return markdown.replaceAllMapped(
      _inlineImage, (m) => '${m[1]}${prefix}附件/${m[2]})');
}

Iterable<String> _imageNames(String markdown) sync* {
  if (!markdown.contains('附件/')) return;
  final body =
      markdown.replaceFirst(RegExp(r'^---\r?\n[\s\S]*?\r?\n---\r?\n'), '');
  for (final match in _inlineImage.allMatches(body)) {
    yield match[2]!;
  }
}

// Validate the image container and pixel budget before handing bytes from
// either a picker, a platform cover or a paired device to the native decoder.
String _imageType(Uint8List bytes) {
  const invalid = FormatException('请选择有效的 JPG、PNG、WebP 或 GIF 图片。');
  if (bytes.length < 14) throw invalid;
  final data = ByteData.sublistView(bytes);
  bool has(int start, String marker) {
    if (start + marker.length > bytes.length) return false;
    for (int i = 0; i < marker.length; i++) {
      if (bytes[start + i] != marker.codeUnitAt(i)) return false;
    }
    return true;
  }

  String checked(String ext, int width, int height) {
    if (width == 0 || height == 0) throw invalid;
    if (width > 16384 || height > 16384 || width * height > 50000000) {
      throw const FormatException('图片分辨率过大，请缩小后再插入。');
    }
    return ext;
  }

  if (bytes.length >= 24 && has(0, '\x89PNG\r\n\x1a\n') && has(12, 'IHDR')) {
    return checked('png', data.getUint32(16), data.getUint32(20));
  }
  if (has(0, 'GIF87a') || has(0, 'GIF89a')) {
    return checked('gif', data.getUint16(6, Endian.little),
        data.getUint16(8, Endian.little));
  }
  if (bytes.length >= 30 && has(0, 'RIFF') && has(8, 'WEBP')) {
    if (has(12, 'VP8X')) {
      int u24(int i) => data.getUint16(i, Endian.little) + (bytes[i + 2] << 16);
      return checked('webp', u24(24) + 1, u24(27) + 1);
    }
    if (has(12, 'VP8 ') && has(23, '\x9d\x01\x2a')) {
      return checked('webp', data.getUint16(26, Endian.little) & 0x3fff,
          data.getUint16(28, Endian.little) & 0x3fff);
    }
    if (has(12, 'VP8L') && bytes[20] == 0x2f) {
      final bits = data.getUint32(21, Endian.little);
      return checked('webp', (bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
    }
  }
  if (has(0, '\xff\xd8\xff')) {
    int i = 2;
    while (i + 4 <= bytes.length && bytes[i] == 0xff) {
      i++;
      if (bytes[i] == 0xff) continue;
      final marker = bytes[i++];
      if (marker == 0xda || marker == 0xd9) break;
      final size = data.getUint16(i);
      if (size < 2 || i + size > bytes.length) break;
      if (marker >= 0xc0 &&
          marker <= 0xcf &&
          marker != 0xc4 &&
          marker != 0xc8 &&
          marker != 0xcc &&
          size >= 8) {
        return checked('jpg', data.getUint16(i + 5), data.getUint16(i + 3));
      }
      i += size;
    }
  }
  throw invalid;
}

String _imageKey(Uint8List bytes) {
  final ext = _imageType(bytes);
  return '${sha256.convert(bytes)}.$ext';
}

extension Images on Library {
  /// Content addresses are relative to every Markdown category, on all OSes.
  /// No original picker filename or remote filesystem path is used.
  String storeImage(List<int> bytes, {String folder = '我的收藏'}) {
    if (!_isFolder(folder, local: true)) throw const FormatException('文件夹不存在。');
    return _saveImage(bytes).replaceFirst('../', '../' * _depth(folder));
  }

  String _saveImage(List<int> bytes, {String? expected}) {
    if (bytes.length > _maxImage) {
      throw const FormatException('单张图片不能超过 8 MiB。');
    }
    final raw = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final name = _imageKey(raw);
    if (expected != null && name != expected) {
      throw const FormatException('图片校验失败。');
    }
    final path = '$_imagePrefix$name';
    if (imageFile(path) != null) return path;
    if (FileSystemEntity.isLinkSync(documents.path)) {
      throw const FileSystemException('文案库不可为链接。');
    }
    final dir = _sub(documents, '附件');
    final file = File(p.join(dir.path, name));
    final type = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const FileSystemException('图片路径不可用。');
    }
    final temporary = File(p.join(dir.path, '${_uuid()}.partial'));
    temporary.createSync(exclusive: true);
    try {
      temporary.writeAsBytesSync(raw, flush: true);
      // Retain a damaged or externally changed copy on a successful repair.
      if (type == FileSystemEntityType.file) {
        file.renameSync('${file.path}.${_uuid()}.bak');
      }
      temporary.renameSync(file.path);
      _verifiedImages[name] = file.statSync();
    } finally {
      if (temporary.existsSync()) temporary.deleteSync();
    }
    return path;
  }

  /// Safe for untrusted Markdown. Only return a verified regular image inside
  /// the managed directory. Do not hash an unchanged file on every UI rebuild.
  File? imageFile(String relative) {
    // Never pass an untrusted relative path to a filesystem operation.
    final name = _relativeImage.firstMatch(relative)?.group(1);
    if (name == null) return null;
    try {
      final dir = p.join(documents.path, '附件');
      if (FileSystemEntity.isLinkSync(documents.path) ||
          FileSystemEntity.isLinkSync(dir)) return null;
      final file = File(p.join(dir, name));
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file) return null;
      final stat = file.statSync();
      if (stat.size < 1 || stat.size > _maxImage) return null;
      final known = _verifiedImages[name];
      if (known == null ||
          known.size != stat.size ||
          known.changed != stat.changed ||
          known.modified != stat.modified) {
        if (_imageKey(file.readAsBytesSync()) != name) return null;
        _verifiedImages[name] = stat;
      }
      return file;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}
