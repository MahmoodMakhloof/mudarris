import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// PBKDF2-HMAC-SHA256 (RFC 8018) over `package:crypto`, which has HMAC but no
/// PBKDF2. Slow on purpose: run it off the UI isolate (`Isolate.run`).
Uint8List pbkdf2HmacSha256({
  required List<int> password,
  required List<int> salt,
  required int iterations,
  int length = 32,
}) {
  if (iterations < 1) throw ArgumentError.value(iterations, 'iterations');
  if (length < 1) throw ArgumentError.value(length, 'length');

  // HMAC key schedule once: K' = H(K) if longer than a block, padded to 64 bytes.
  var key = password;
  if (key.length > 64) key = sha256.convert(key).bytes;
  final ipad = Uint8List(64);
  final opad = Uint8List(64);
  for (var i = 0; i < 64; i++) {
    final k = i < key.length ? key[i] : 0;
    ipad[i] = k ^ 0x36;
    opad[i] = k ^ 0x5c;
  }
  // Two scratch buffers: [pad | message], reused for every iteration.
  final inner = Uint8List(64 + 32)..setRange(0, 64, ipad);
  final outer = Uint8List(64 + 32)..setRange(0, 64, opad);

  List<int> hmac(List<int> message) {
    final List<int> innerHash;
    if (message.length == 32) {
      inner.setRange(64, 96, message);
      innerHash = sha256.convert(inner).bytes;
    } else {
      innerHash = sha256.convert([...ipad, ...message]).bytes;
    }
    outer.setRange(64, 96, innerHash);
    return sha256.convert(outer).bytes;
  }

  final out = Uint8List(length);
  final blocks = (length + 31) ~/ 32;
  for (var block = 1; block <= blocks; block++) {
    var u = hmac([
      ...salt,
      (block >> 24) & 0xff,
      (block >> 16) & 0xff,
      (block >> 8) & 0xff,
      block & 0xff,
    ]);
    final t = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac(u);
      for (var j = 0; j < 32; j++) {
        t[j] ^= u[j];
      }
    }
    final offset = (block - 1) * 32;
    final n = (length - offset) < 32 ? length - offset : 32;
    out.setRange(offset, offset + n, t);
  }
  return out;
}
