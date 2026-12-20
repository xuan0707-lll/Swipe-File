// App icons on all four platforms come from the same source artwork.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

// The original red artwork, also used directly by tool/mac/build.sh.
const _source = 'assets/icon.png';
const _sourceSha =
    '2f2ae2c299fa87ae0a9b61be0c9e832d143282de364077beb069eac48959e636';
const _tolerance = 10.0;

class _Pixels {
  _Pixels(this.width, this.height, this.rgba);
  final int width;
  final int height;
  final Uint8List rgba;
}

Future<_Pixels> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  return _Pixels(image.width, image.height, data!.buffer.asUint8List());
}

/// Composites a straight-alpha pixel over [back] and returns RGB.
List<double> _over(Uint8List p, int i, double back) {
  final a = p[i + 3] / 255;
  return [for (var c = 0; c < 3; c++) p[i + c] * a + back * (1 - a)];
}

/// Mean colour of each grid cell of an output image.
List<List<double>> _cells(_Pixels image, double back, int grid) {
  final sums = List.generate(grid * grid, (_) => [0.0, 0.0, 0.0, 0.0]);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final rgb = _over(image.rgba, (y * image.width + x) * 4, back);
      final cell =
          sums[(y * grid ~/ image.height) * grid + x * grid ~/ image.width];
      for (var c = 0; c < 3; c++) {
        cell[c] += rgb[c];
      }
      cell[3]++;
    }
  }
  return [
    for (final s in sums) [for (var c = 0; c < 3; c++) s[c] / s[3]],
  ];
}

/// Mean colour of the source pixels that land in each output grid cell.
/// [place] maps a source coordinate to the output's 0..1 space.
List<List<double>> _expected(
  _Pixels src,
  double back,
  double Function(double) place,
  int grid,
  int side,
) {
  // Assign each source pixel to an output pixel first, then to the same
  // cell that output pixel belongs to in [_cells].
  int cellOf(double t) => (t * side).floor() * grid ~/ side;
  final sums = List.generate(grid * grid, (_) => [0.0, 0.0, 0.0, 0.0]);
  for (var y = 0; y < src.height; y++) {
    final v = place(y + 0.5);
    if (v < 0 || v >= 1) continue;
    for (var x = 0; x < src.width; x++) {
      final u = place(x + 0.5);
      if (u < 0 || u >= 1) continue;
      final rgb = _over(src.rgba, (y * src.width + x) * 4, back);
      final cell = sums[cellOf(v) * grid + cellOf(u)];
      for (var c = 0; c < 3; c++) {
        cell[c] += rgb[c];
      }
      cell[3]++;
    }
  }
  return [
    for (final s in sums)
      s[3] == 0
          ? [back, back, back]
          : [for (var c = 0; c < 3; c++) s[c] / s[3]],
  ];
}

double _distance(List<List<double>> a, List<List<double>> b) {
  var worst = 0.0;
  for (var i = 0; i < a.length; i++) {
    for (var c = 0; c < 3; c++) {
      worst = worst > (a[i][c] - b[i][c]).abs()
          ? worst
          : (a[i][c] - b[i][c]).abs();
    }
  }
  return worst;
}

double _identity(double s) => s / 1024;
// iOS: the 862 pt white tile (source 81..943) fills the whole canvas.
double _iosTile(double s) => (s - 81) / 862;
// Android adaptive foreground: the 864 px squircle spans 66 of 108 dp.
const _androidCanvas = 864 * 108 ~/ 66;
double _androidForeground(double s) =>
    (s + (_androidCanvas - 1024) ~/ 2) / _androidCanvas;

List<(int, Uint8List)> _icoEntries(Uint8List ico) {
  final data = ByteData.sublistView(ico);
  expect(data.getUint16(2, Endian.little), 1, reason: 'ICO type');
  final count = data.getUint16(4, Endian.little);
  return [
    for (var i = 0; i < count; i++)
      (
        data.getUint8(6 + i * 16) == 0 ? 256 : data.getUint8(6 + i * 16),
        ico.sublist(
          data.getUint32(6 + i * 16 + 12, Endian.little),
          data.getUint32(6 + i * 16 + 12, Endian.little) +
              data.getUint32(6 + i * 16 + 8, Endian.little),
        ),
      ),
  ];
}

void main() {
  late _Pixels source;

  setUpAll(() async {
    final bytes = File(_source).readAsBytesSync();
    expect(sha256.convert(bytes).toString(), _sourceSha, reason: '源图已变更');
    source = await _decode(bytes);
    expect((source.width, source.height), (1024, 1024));
  });

  Future<void> matches(
    String path,
    Uint8List bytes,
    int side, {
    double back = 255,
    double Function(double) place = _identity,
  }) async {
    final image = await _decode(bytes);
    expect((image.width, image.height), (side, side), reason: path);
    // Small icons have few pixels per cell; edges smear into neighbours.
    final grid = side < 64 ? 4 : 8;
    final diff = _distance(
      _cells(image, back, grid),
      _expected(source, back, place, grid, side),
    );
    expect(diff, lessThan(_tolerance), reason: '$path 与源图不一致（差 $diff）');
  }

  test('Mac 预览版与应用内图标均使用原版红色声波', () {
    final bar = 4 * (510 * source.width + 290);
    expect(source.rgba.sublist(bar, bar + 4), [255, 56, 42, 255]);
  });

  test('Mac AppIcon 资源尺寸齐全且由源图生成', () async {
    const folder = 'macos/Runner/Assets.xcassets/AppIcon.appiconset';
    final catalog = jsonDecode(
      File('$folder/Contents.json').readAsStringSync(),
    );
    final sizes = <int>{};
    for (final slot in catalog['images'] as List) {
      final points = double.parse((slot['size'] as String).split('x').first);
      final scale = double.parse((slot['scale'] as String).replaceAll('x', ''));
      final side = (points * scale).round();
      sizes.add(side);
      await matches(
        slot['filename'],
        File('$folder/${slot['filename']}').readAsBytesSync(),
        side,
      );
    }
    expect(sizes, containsAll([16, 32, 64, 128, 256, 512, 1024]));
  });

  test('原生控制中心按钮保留魔法棒，不改 App 图标', () {
    final control = File(
      'ios/InspirationControl/Control.swift',
    ).readAsStringSync();
    expect(control, contains('Label("存到灵感库", systemImage: "wand.and.stars")'));
    expect(control, contains('.displayName("存到灵感库")'));
    final actions = File(
      'ios/Runner/SyncPendingIntent.swift',
    ).readAsStringSync();
    expect(actions, contains('systemImageName: "wand.and.stars"'));
    const assets = 'ios/Runner/Assets.xcassets';
    expect(
      File('$assets/CaptureMark.imageset/CaptureMark.png').readAsBytesSync(),
      File(
        '$assets/AppIcon.appiconset/Icon-App-60x60@3x.png',
      ).readAsBytesSync(),
    );
  });

  test('iOS AppIcon 尺寸齐全且由源图生成', () async {
    const folder = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
    final catalog = jsonDecode(
      File('$folder/Contents.json').readAsStringSync(),
    );
    final slots = catalog['images'] as List;
    expect(slots.length, greaterThanOrEqualTo(18));
    for (final slot in slots) {
      final points = double.parse((slot['size'] as String).split('x').first);
      final scale = double.parse((slot['scale'] as String).replaceAll('x', ''));
      final path = '$folder/${slot['filename']}';
      await matches(
        path,
        File(path).readAsBytesSync(),
        (points * scale).round(),
        back: 250,
        place: _iosTile,
      );
    }
  });

  test('安卓启动图标各密度齐全且由源图生成', () async {
    const res = 'android/app/src/main/res';
    for (final (name, scale) in [
      ('mdpi', 1.0),
      ('hdpi', 1.5),
      ('xhdpi', 2.0),
      ('xxhdpi', 3.0),
      ('xxxhdpi', 4.0),
    ]) {
      final legacy = '$res/mipmap-$name/ic_launcher.png';
      await matches(
        legacy,
        File(legacy).readAsBytesSync(),
        (48 * scale).round(),
      );
      final fore = '$res/mipmap-$name/ic_launcher_foreground.png';
      await matches(
        fore,
        File(fore).readAsBytesSync(),
        (108 * scale).round(),
        place: _androidForeground,
      );
    }
    final adaptive = File(
      '$res/mipmap-anydpi-v26/ic_launcher.xml',
    ).readAsStringSync();
    expect(adaptive, contains('@mipmap/ic_launcher_foreground'));
  });

  test('Windows ico 含 16 到 256 各尺寸且由源图生成', () async {
    const path = 'windows/runner/resources/app_icon.ico';
    final entries = _icoEntries(File(path).readAsBytesSync());
    expect(
      entries.map((e) => e.$1).toSet(),
      containsAll([16, 24, 32, 48, 64, 128, 256]),
    );
    for (final (side, bytes) in entries) {
      await matches('$path@$side', bytes, side);
    }
  });
}
