part of 'screens.dart';

/// Sidebar section id of a source view. ':' can't appear in a folder name.
String _sourceSection(String source) => 'source:$source';
String? _sourceOf(String section) =>
    section.startsWith('source:') ? section.substring(7) : null;
String _sectionName(String section) =>
    _sourceOf(section) ?? section.split('/').last;

/// The source of a saved note or a pending link, or ''.
String _entrySource(Entry e) {
  final named = sourcePlatform(e.platform);
  return named.isNotEmpty ? named : sourcePlatform(e.url);
}

/// One monochrome mark across source filters, list rows and the reader.
/// Draw against the surrounding background, including the selected row tint.
Widget _platformIcon(String source, {double size = 17, Color color = _slate}) =>
    SizedBox.square(
      key: ValueKey('${source}图标'),
      dimension: size,
      child: CustomPaint(painter: _PlatformMark(source, color)),
    );

class _PlatformMark extends CustomPainter {
  final String source;
  final Color color;
  const _PlatformMark(this.source, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    // The three reference glyphs share a baseline and an optical center.
    canvas.save();
    canvas.scale(size.width / 216);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (source) {
      case '抖音':
        canvas.drawPath(
          Path()
            ..moveTo(119, 141)
            ..lineTo(119, 33)
            ..cubicTo(124, 68, 149, 82, 180, 86),
          pen..strokeWidth = 22,
        );
        canvas.translate(81, 156);
        canvas.rotate(-0.65);
        canvas.drawOval(
          const Rect.fromLTWH(-49, -31, 98, 62),
          Paint()..color = color,
        );
      case '小红书':
        canvas.drawPath(
          Path()
            ..moveTo(39, 178)
            ..cubicTo(11, 150, 42, 97, 70, 78)
            ..cubicTo(99, 58, 149, 39, 166, 64)
            ..cubicTo(193, 102, 145, 152, 114, 169)
            ..cubicTo(83, 186, 54, 191, 39, 178)
            ..close()
            ..moveTo(39, 178)
            ..quadraticBezierTo(29, 185, 19, 187)
            ..moveTo(161, 59)
            ..quadraticBezierTo(165, 39, 183, 29)
            ..moveTo(161, 59)
            ..quadraticBezierTo(180, 55, 189, 61),
          pen..strokeWidth = 16,
        );
        canvas.drawPath(
          Path()
            ..moveTo(68, 130)
            ..lineTo(78, 141)
            ..moveTo(96, 106)
            ..lineTo(107, 119)
            ..moveTo(129, 88)
            ..lineTo(138, 98),
          pen..strokeWidth = 13,
        );
      case '哔哩哔哩':
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(21, 58, 195, 176),
            const Radius.circular(29),
          ),
          pen..strokeWidth = 19,
        );
        canvas.drawPath(
          Path()
            ..moveTo(59, 28)
            ..lineTo(89, 58)
            ..moveTo(157, 28)
            ..lineTo(127, 58)
            ..moveTo(64, 176)
            ..lineTo(61, 189)
            ..moveTo(152, 176)
            ..lineTo(155, 189)
            ..moveTo(55, 112)
            ..lineTo(76, 103)
            ..moveTo(140, 103)
            ..lineTo(161, 112),
          pen..strokeWidth = 18,
        );
        canvas.drawPath(
          Path()
            ..moveTo(85, 130)
            ..cubicTo(88, 146, 102, 145, 108, 130)
            ..cubicTo(114, 145, 128, 146, 131, 130),
          pen..strokeWidth = 12,
        );
      case '公众号':
        // Two overlapping chat bubbles matching the optical weight of sibling marks.
        final stroke = pen..strokeWidth = 17;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(22, 34, 146, 134),
            const Radius.circular(48),
          ),
          stroke,
        );
        canvas.drawPath(
          Path()
            ..moveTo(52, 128)
            ..lineTo(38, 152)
            ..lineTo(74, 134),
          stroke,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(86, 86, 194, 174),
            const Radius.circular(42),
          ),
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 16,
        );
        canvas.drawPath(
          Path()
            ..moveTo(166, 170)
            ..lineTo(182, 190)
            ..lineTo(148, 174),
          pen..strokeWidth = 16,
        );
        canvas.drawCircle(const Offset(66, 80), 8, Paint()..color = color);
        canvas.drawCircle(const Offset(102, 80), 8, Paint()..color = color);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlatformMark old) =>
      old.source != source || old.color != color;
}

/// Folder line colors. 'gray' is the original folder icon color.
const _folderPalette = <String, (String, Color?)>{
  'gray': ('默认灰', null),
  'red': ('红色', Color(0xffe5484d)),
  'orange': ('橙色', Color(0xffe08a1c)),
  'yellow': ('黄色', Color(0xffd4a20a)),
  'green': ('绿色', Color(0xff2e9d62)),
  'blue': ('蓝色', Color(0xff1478f8)),
  'purple': ('紫色', Color(0xff8e4ec6)),
  'pink': ('粉色', Color(0xffd6409f)),
};
