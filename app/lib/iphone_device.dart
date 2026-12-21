import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

/// No private keys, pairing records or credentials pass through the discovery API.
class PhoneTarget {
  final String serial;
  final bool usb;
  final bool coreDevice;
  final DateTime? previousExpiry;
  final bool packageUpgrade;
  const PhoneTarget(
    this.serial, {
    required this.usb,
    this.coreDevice = false,
    this.previousExpiry,
    this.packageUpgrade = false,
  });
  String get key =>
      sha256.convert(utf8.encode(serial.toLowerCase())).toString();
  String get suffix => serial.substring(serial.length - 4);
}

XmlElement? _value(XmlElement dict, String key) {
  final fields = dict.childElements.toList();
  for (var i = 0; i + 1 < fields.length; i += 2) {
    if (fields[i].localName == 'key' && fields[i].innerText == key) {
      return fields[i + 1];
    }
  }
  return null;
}

List<PhoneTarget> parsePhoneList(String body) {
  final root = XmlDocument.parse(body).rootElement.getElement('dict');
  final list = root == null ? null : _value(root, 'DeviceList');
  if (list == null) return const [];
  final found = <String, PhoneTarget>{};
  for (final device in list.findElements('dict')) {
    final properties = _value(device, 'Properties');
    if (properties == null) continue;
    final serial = _value(properties, 'SerialNumber')?.innerText ?? '';
    final kind = _value(properties, 'ConnectionType')?.innerText;
    if (!RegExp(
          r'^(?:[a-fA-F0-9]{8}-[a-fA-F0-9]{16}|[a-fA-F0-9]{40})$',
        ).hasMatch(serial) ||
        (kind != 'USB' && kind != 'Network'))
      continue;
    final item = PhoneTarget(serial, usb: kind == 'USB');
    if (item.usb || !found.containsKey(item.key)) found[item.key] = item;
  }
  return found.values.toList();
}

/// Query only Apple's local usbmux service. Never fall back to the first phone.
Future<List<PhoneTarget>> connectedPhones() async {
  final socket = await Socket.connect(
    Platform.isWindows
        ? InternetAddress.loopbackIPv4
        : InternetAddress('/var/run/usbmuxd', type: InternetAddressType.unix),
    Platform.isWindows ? 27015 : 0,
    timeout: const Duration(seconds: 3),
  );
  try {
    final request = utf8.encode(
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<plist version="1.0"><dict><key>MessageType</key><string>ListDevices</string>'
      '<key>ProgName</key><string>InspirationInbox</string><key>kLibUSBMuxVersion</key>'
      '<integer>3</integer></dict></plist>',
    );
    final header = ByteData(16);
    for (final (index, field) in [16 + request.length, 1, 8, 1].indexed) {
      header.setUint32(index * 4, field, Endian.little);
    }
    socket.add(header.buffer.asUint8List());
    socket.add(request);
    final bytes = BytesBuilder();
    await for (final part in socket.timeout(const Duration(seconds: 4))) {
      bytes.add(part);
      if (bytes.length < 16) continue;
      final data = bytes.toBytes();
      final reply = ByteData.sublistView(data);
      int field(int offset) => reply.getUint32(offset, Endian.little);
      final size = field(0);
      if (size <= 16 ||
          size > 1024 * 1024 ||
          field(4) != 1 ||
          field(8) != 8 ||
          field(12) != 1)
        throw const FormatException();
      if (data.length >= size)
        return parsePhoneList(utf8.decode(data.sublist(16, size)));
    }
    throw const FormatException();
  } finally {
    socket.destroy();
  }
}

/// iOS validates signatures at install. Read *both* dates from that run's
/// archived result for scheduling, never infer success by adding seven days.
DateTime installedExpiry(Uint8List ipa, String serial) {
  if (ipa.length > 128 * 1024 * 1024) throw const FormatException();
  final decoder = ZipDecoder();
  final archive = decoder.decodeBytes(ipa);
  // A signed result may be unpacked by the system's archive tool on Mac.
  // Validate the directory before passing it across that boundary.
  final seen = <String>{};
  var total = 0;
  for (final entry in decoder.directory.fileHeaders) {
    final name = entry.filename;
    final path = name.endsWith('/') ? name.substring(0, name.length - 1) : name;
    final kind = ((entry.externalFileAttributes ?? 0) >> 16) & 0xf000;
    total += entry.uncompressedSize ?? 0;
    if (!seen.add(path.toLowerCase()) ||
        seen.length > 20000 ||
        total > 512 * 1024 * 1024 ||
        (kind != 0 && kind != 0x4000 && kind != 0x8000) ||
        path.contains('\\') ||
        path.contains(':') ||
        path.contains('\x00') ||
        (path != 'Payload' &&
            path != 'Payload/Runner.app' &&
            !path.startsWith('Payload/Runner.app/')) ||
        path.split('/').any((v) => v.isEmpty || v == '.' || v == '..')) {
      throw const FormatException();
    }
  }
  const base = 'Payload/Runner.app/';
  const profiles = [
    '${base}embedded.mobileprovision',
    '${base}PlugIns/InspirationControl.appex/embedded.mobileprovision',
  ];
  DateTime? earliest;
  String? appId;
  for (final path in profiles) {
    final entry = archive.findFile(path);
    if (entry == null || entry.size > 2 * 1024 * 1024)
      throw const FormatException();
    final bytes = entry.content as List<int>;
    final payload = latin1.decode(bytes);
    final start = payload.indexOf('<plist');
    final end = payload.indexOf('</plist>', start < 0 ? 0 : start);
    if (start < 0 || end < start) throw const FormatException();
    final doc = XmlDocument.parse(utf8.decode(bytes.sublist(start, end + 8)));
    final dict = doc.rootElement.getElement('dict')!;
    final expiry = DateTime.parse(
      _value(dict, 'ExpirationDate')!.innerText,
    ).toUtc();
    final id = _value(
      _value(dict, 'Entitlements')!,
      'application-identifier',
    )!.innerText;
    if (appId == null) {
      if (!RegExp(
        r'^[A-Z0-9]{10}\.com\.inspirationinbox\.inspirationNext(?:\.[A-Z0-9]{10})?$',
      ).hasMatch(id)) {
        throw const FormatException();
      }
      appId = id;
    } else if (id != '$appId.Control') {
      throw const FormatException();
    }
    if (!_value(dict, 'ProvisionedDevices')!
        .findElements('string')
        .any(
          (element) => element.innerText.toLowerCase() == serial.toLowerCase(),
        ))
      throw const FormatException();
    if (earliest == null || expiry.isBefore(earliest)) earliest = expiry;
  }
  return earliest!;
}
