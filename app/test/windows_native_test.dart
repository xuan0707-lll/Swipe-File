// Windows host resources that the Mac CI cannot build. Behaviour of the
// native code is asserted by tool/windows/startup-check.ps1 on Windows CI.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  test('托盘图标取 app_icon.ico 里的小尺寸', () {
    final rc = _read('windows/runner/Runner.rc');
    expect(
      rc,
      matches(RegExp(r'IDI_APP_ICON\s+ICON\s+"resources\\\\app_icon\.ico"')),
    );
    final tray = _read('windows/runner/background.cpp');
    expect(
      tray,
      matches(
        RegExp(
          r'LoadImageW\(\s*GetModuleHandleW\(nullptr\),\s*'
          r'MAKEINTRESOURCEW\(IDI_APP_ICON\),\s*IMAGE_ICON,\s*'
          r'GetSystemMetrics\(SM_CXSMICON\),\s*GetSystemMetrics\(SM_CYSMICON\)',
        ),
      ),
    );
  });

  test('提示条的固定文字与 Mac 相同', () {
    final mac = _read('../tool/mac/CaptureHotKey.swift');
    final windows = _read('windows/runner/capture_hotkey.cpp');
    final shown = RegExp(
      r'(?:CaptureHUD\.show\(|\?\? )"([^"]+)"',
    ).allMatches(mac).map((m) => m[1]!).toSet();
    expect(shown, containsAll(['请先复制作品链接', '未能收藏，请重试']));
    for (final text in shown) {
      expect(windows, contains('"$text"'), reason: text);
    }
  });
}
