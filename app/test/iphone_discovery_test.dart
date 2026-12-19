import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inspiration_next/iphone_device.dart';
import 'package:inspiration_next/iphone_install.dart';
import 'package:inspiration_next/iphone_signing.dart';

const serial = '00000001-0000000000001234';

String row(String type, String id) =>
    '<dict><key>Properties</key><dict><key>ConnectionType</key>'
    '<string>$type</string><key>SerialNumber</key>'
    '<string>$id</string></dict></dict>';

// Redirect only this test's connection to an ephemeral loopback socket. Never
// open the actual Apple service, even on a computer with a paired phone.
Future<List<PhoneTarget>> probe(String entries, {int tag = 1}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final peer = server.first.timeout(const Duration(seconds: 4));
  final link = await Socket.connect(server.address, server.port);
  final client = await peer;
  final sender = () async {
    final bytes = BytesBuilder();
    await for (final piece in client.timeout(const Duration(seconds: 4))) {
      bytes.add(piece);
      final data = bytes.toBytes();
      if (data.length < 16) continue;
      final header = ByteData.sublistView(data);
      final size = header.getUint32(0, Endian.little);
      if (data.length < size) continue;
      expect(data.length, size);
      expect(
        [
          for (int i in [4, 8, 12]) header.getUint32(i, Endian.little),
        ],
        [1, 8, 1],
      );
      expect(
        utf8.decode(data.sublist(16)),
        contains('<string>ListDevices</string>'),
      );
      final text = utf8.encode(
        '<plist version="1.0"><dict><key>DeviceList</key>'
        '<array>$entries</array></dict></plist>',
      );
      final reply = ByteData(16);
      for (final field in [16 + text.length, 1, 8, tag].indexed) {
        reply.setUint32(field.$1 * 4, field.$2, Endian.little);
      }
      final message = [...reply.buffer.asUint8List(), ...text];
      for (final segment in [
        message.sublist(0, 5),
        message.sublist(5, 25),
        message.sublist(25),
      ]) {
        client.add(segment);
        await client.flush();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return;
    }
    fail('No complete ListDevices request');
  }();
  try {
    return await IOOverrides.runZoned(
      () => SidelightSigning(Directory.systemTemp).discover(),
      socketConnect:
          (
            dynamic host,
            int port, {
            dynamic sourceAddress,
            int sourcePort = 0,
            Duration? timeout,
          }) async {
            expect(
              (host as InternetAddress).address,
              Platform.isWindows ? '127.0.0.1' : '/var/run/usbmuxd',
            );
            expect(port, Platform.isWindows ? 27015 : 0);
            return link;
          },
    );
  } finally {
    try {
      await sender;
    } finally {
      link.destroy();
      client.destroy();
      await server.close();
    }
  }
}

void main() {
  test(
    'USB and network discovery over a fragmented device-service reply',
    () async {
      final attached = await probe(
        row('USB', serial) + row('Network', serial) + row('Network', 'invalid'),
      );
      expect(attached.single.usb, isTrue);
      final wireless = await probe(row('Network', serial));
      expect(wireless.single.usb, isFalse);
      expect(wireless.single.key, attached.single.key);
      expect(await probe(''), isEmpty);
    },
  );
  test('An unrelated service reply is a retryable discovery error', () async {
    await expectLater(
      probe(row('Network', serial), tag: 2),
      throwsA(isA<InstallIssue>().having((e) => e.retry, 'retry', true)),
    );
  });
}
