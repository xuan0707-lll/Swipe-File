import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/controller.dart';

void main() {
  test('macOS prefers en0 Wi-Fi over Parallels bridge and VPN adapters', () {
    final picked = selectPreferredLanAddress(
      [
        ('bridge100', InternetAddress('10.211.55.2')),
        ('bridge101', InternetAddress('10.37.129.2')),
        ('utun4', InternetAddress('198.18.0.1')),
        ('en0', InternetAddress('192.168.110.13')),
      ],
      isMacOS: true,
      isWindows: false,
    );
    expect(picked?.address, '192.168.110.13');
  });

  test('macOS prefers 192.168 subnet over 10.x virtual address when unranked', () {
    final picked = selectPreferredLanAddress(
      [
        ('bridge100', InternetAddress('10.211.55.2')),
        ('en5', InternetAddress('172.20.10.2')),
      ],
      isMacOS: true,
      isWindows: false,
    );
    expect(picked?.address, '172.20.10.2');
  });

  test('Windows prefers Wi-Fi 192.168 over Hyper-V and Clash adapters', () {
    final picked = selectPreferredLanAddress(
      [
        ('vEthernet (WSL)', InternetAddress('172.25.16.1')),
        ('Clash', InternetAddress('198.18.0.1')),
        ('WLAN', InternetAddress('192.168.1.24')),
      ],
      isMacOS: false,
      isWindows: true,
    );
    expect(picked?.address, '192.168.1.24');
  });
}
