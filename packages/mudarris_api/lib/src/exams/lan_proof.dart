import 'dart:convert';

import 'package:crypto/crypto.dart';

/// LAN exam proof and student login ticket, keyed with the per-tenant LAN secret
/// (`GET /exams/lan-secret`). Mirrors apps/api/src/exams/lan-proof.ts and docs/SYNC_PROTOCOL.md
/// "LAN exam secret": the HMAC key is the **32 decoded bytes** of the base64url secret, never its text.

/// Decodes a base64url secret (padded or not) to its 32 key bytes; throws [FormatException] otherwise.
List<int> _key(String secretB64url) {
  final s = secretB64url.replaceAll('=', '');
  final bytes = base64Url.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));
  if (bytes.length != 32) {
    throw const FormatException('LAN secret must decode to 32 bytes');
  }
  return bytes;
}

String _hmacHex(String secretB64url, String message) =>
    Hmac(sha256, _key(secretB64url)).convert(utf8.encode(message)).toString();

/// `hex(HMAC-SHA256(key, "mudarris-exam|v<version>|<nonce>"))`, lowercase hex.
String lanProof({
  required String secretB64url,
  required int version,
  required String nonce,
}) => _hmacHex(secretB64url, 'mudarris-exam|v$version|$nonce');

/// `hex(HMAC-SHA256(key, "mudarris-exam-login|v<version>|<studentId lowercase>"))`, lowercase hex.
String lanTicket({
  required String secretB64url,
  required int version,
  required String studentId,
}) => _hmacHex(
  secretB64url,
  'mudarris-exam-login|v$version|${studentId.toLowerCase()}',
);

/// Compares two strings (proofs, tickets) without an early exit on the first differing code unit.
bool constantTimeEquals(String a, String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < x.length; i++) {
    diff |= x[i] ^ (i < y.length ? y[i] : 0);
  }
  return diff == 0;
}
