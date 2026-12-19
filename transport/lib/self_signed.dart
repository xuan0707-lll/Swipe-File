/// Pure-Dart self-signed pairing certificate, for desktops without OpenSSL.
/// Matches `openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=...`:
/// X.509 v3, sha256WithRSAEncryption, CA:TRUE, subject/authority key IDs.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:pointycastle/export.dart';

/// Writes a PEM certificate and an unencrypted PKCS#8 PEM key.
/// Key generation runs on a background isolate.
Future<void> writeSelfSignedCertificate({
  required File certificate,
  required File privateKey,
  String commonName = 'InspirationInbox',
  int days = 365,
}) async {
  final (cert, key) =
      await Isolate.run(() => _generate(commonName, days, DateTime.now()));
  final keyNext = File('${privateKey.path}.new'),
      certNext = File('${certificate.path}.new');
  await keyNext.writeAsString(_pem('PRIVATE KEY', key), flush: true);
  await certNext.writeAsString(_pem('CERTIFICATE', cert), flush: true);
  await keyNext.rename(privateKey.path);
  await certNext.rename(certificate.path);
}

(Uint8List, Uint8List) _generate(String name, int days, DateTime now) {
  final seed = Random.secure();
  final random = FortunaRandom()
    ..seed(KeyParameter(
        Uint8List.fromList(List.generate(32, (_) => seed.nextInt(256)))));
  final generator = RSAKeyGenerator()
    ..init(ParametersWithRandom(
        RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64), random));
  final pair = generator.generateKeyPair();
  final public = pair.publicKey as RSAPublicKey;
  final private = pair.privateKey as RSAPrivateKey;

  final rsaAlgorithm = _seq([_oid('1.2.840.113549.1.1.1'), _null]);
  final signatureAlgorithm = _seq([_oid('1.2.840.113549.1.1.11'), _null]);
  final publicKey = _seq([_int(public.modulus!), _int(public.exponent!)]);
  final keyId = Uint8List.fromList(hash.sha1.convert(publicKey).bytes);
  final subject = _seq([
    _set([
      _seq([_oid('2.5.4.3'), _tlv(0x0c, utf8.encode(name))])
    ])
  ]);
  // Allow for a phone clock that is slightly behind the desktop.
  final start = now.toUtc().subtract(const Duration(hours: 1));
  final serial = Uint8List.fromList(List.generate(16, (_) => seed.nextInt(256)))
    ..[0] &= 0x7f;
  final tbs = _seq([
    _tlv(0xa0, _int(BigInt.two)),
    _int(_unsigned(serial)),
    signatureAlgorithm,
    subject,
    _seq([_time(start), _time(start.add(Duration(days: days)))]),
    subject,
    _seq([rsaAlgorithm, _bits(publicKey)]),
    _tlv(
        0xa3,
        _seq([
          _seq([_oid('2.5.29.14'), _octets(_octets(keyId))]),
          _seq([
            _oid('2.5.29.35'),
            _octets(_seq([_tlv(0x80, keyId)]))
          ]),
          _seq([
            _oid('2.5.29.19'),
            _tlv(0x01, [0xff]),
            _octets(_seq([
              _tlv(0x01, [0xff])
            ]))
          ]),
        ])),
  ]);
  final signer = RSASigner(SHA256Digest(), '0609608648016503040201')
    ..init(true, PrivateKeyParameter<RSAPrivateKey>(private));
  final signature = signer.generateSignature(tbs).bytes;
  final cert = _seq([tbs, signatureAlgorithm, _bits(signature)]);

  final p = private.p!, q = private.q!, d = private.privateExponent!;
  final rsaPrivate = _seq([
    _int(BigInt.zero),
    _int(public.modulus!),
    _int(public.exponent!),
    _int(d),
    _int(p),
    _int(q),
    _int(d % (p - BigInt.one)),
    _int(d % (q - BigInt.one)),
    _int(q.modInverse(p)),
  ]);
  final pkcs8 = _seq([_int(BigInt.zero), rsaAlgorithm, _octets(rsaPrivate)]);
  return (cert, pkcs8);
}

String _pem(String label, List<int> der) {
  final body = base64.encode(der);
  final lines = [
    for (var i = 0; i < body.length; i += 64)
      body.substring(i, min(i + 64, body.length))
  ];
  return '-----BEGIN $label-----\n${lines.join('\n')}\n-----END $label-----\n';
}

Uint8List _tlv(int tag, List<int> content) {
  final n = content.length;
  final length = <int>[];
  if (n < 0x80) {
    length.add(n);
  } else {
    final bytes = <int>[];
    for (var v = n; v > 0; v >>= 8) {
      bytes.insert(0, v & 0xff);
    }
    length
      ..add(0x80 | bytes.length)
      ..addAll(bytes);
  }
  return Uint8List.fromList([tag, ...length, ...content]);
}

Uint8List _seq(List<List<int>> items) => _tlv(0x30, items.expand((e) => e).toList());
Uint8List _set(List<List<int>> items) => _tlv(0x31, items.expand((e) => e).toList());
Uint8List _octets(List<int> b) => _tlv(0x04, b);
Uint8List _bits(List<int> b) => _tlv(0x03, [0, ...b]);
final _null = Uint8List.fromList([0x05, 0x00]);

BigInt _unsigned(List<int> bytes) =>
    bytes.fold(BigInt.zero, (v, b) => (v << 8) | BigInt.from(b));

Uint8List _int(BigInt value) {
  assert(!value.isNegative);
  final bytes = <int>[];
  for (var v = value; v > BigInt.zero; v >>= 8) {
    bytes.insert(0, (v & BigInt.from(0xff)).toInt());
  }
  if (bytes.isEmpty || bytes.first & 0x80 != 0) bytes.insert(0, 0);
  return _tlv(0x02, bytes);
}

Uint8List _oid(String dotted) {
  final parts = dotted.split('.').map(int.parse).toList();
  final out = <int>[parts[0] * 40 + parts[1]];
  for (final part in parts.skip(2)) {
    final chunk = <int>[part & 0x7f];
    for (var v = part >> 7; v > 0; v >>= 7) {
      chunk.insert(0, 0x80 | (v & 0x7f));
    }
    out.addAll(chunk);
  }
  return _tlv(0x06, out);
}

Uint8List _time(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  final u = t.toUtc();
  // UTCTime covers 1950–2049; GeneralizedTime afterwards (RFC 5280).
  final text = u.year < 2050
      ? '${two(u.year % 100)}${two(u.month)}${two(u.day)}${two(u.hour)}${two(u.minute)}${two(u.second)}Z'
      : '${u.year}${two(u.month)}${two(u.day)}${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
  return _tlv(u.year < 2050 ? 0x17 : 0x18, ascii.encode(text));
}
