import 'dart:math';

/// Family access codes and student card codes. Mirrors apps/api/src/access-codes/codes.ts and the
/// `cardCode` rule in src/students/student.commands.ts.

/// Crockford base32 (no I, L, O, U).
const crockfordAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

const _codeLen = 12;
const _cardLen = 8;

/// Base of the access-code QR payload (`https://mudarris.online/k/XXXX-XXXX-XXXX`).
const accessCodeQrBase = 'https://mudarris.online/k/';

final _strip = RegExp(r'[-\s]');
final _il = RegExp('[IL]');
final _cardRe = RegExp(r'^[0-9A-HJKMNP-TV-Z]{8}$');
final _qrRe = RegExp(
  r'^https?://mudarris\.online/k/([^/?#]+)/?(?:[?#].*)?$',
  caseSensitive: false,
);
final _random = Random.secure();

bool _inAlphabet(String s) => s.split('').every(crockfordAlphabet.contains);

/// Uppercase, strip `-` and whitespace, `I`/`L` -> `1`, `O` -> `0`; null unless the result is 12
/// alphabet chars (`normalizeCode`).
String? normalizeAccessCode(String input) {
  final c = input
      .toUpperCase()
      .replaceAll(_strip, '')
      .replaceAll(_il, '1')
      .replaceAll('O', '0');
  return c.length == _codeLen && _inAlphabet(c) ? c : null;
}

/// `XXXX-XXXX-XXXX` (`formatCode`).
///
/// Expects a normalised 12-char code (the output of [normalizeAccessCode]); anything else is a
/// programming error (asserted in debug and tests).
String formatAccessCode(String c) {
  assert(
    normalizeAccessCode(c) == c,
    'formatAccessCode expects a normalised 12-char code',
  );
  return '${c.substring(0, 4)}-${c.substring(4, 8)}-${c.substring(8, 12)}';
}

/// The access code in a scanned QR: `https://mudarris.online/k/<code>` (any case, with or without
/// dashes, ignoring a trailing slash, query or fragment), or a bare formatted or raw code. Null if
/// the payload holds no valid code.
String? accessCodeFromQr(String payload) {
  final p = payload.trim();
  final m = _qrRe.firstMatch(p);
  if (m != null) {
    try {
      return normalizeAccessCode(Uri.decodeComponent(m.group(1)!));
    } catch (_) {
      // Malformed escapes (`/k/%ZZ`: ArgumentError) or invalid UTF-8 (`/k/%FF`: FormatException).
      return null;
    }
  }
  if (p.contains('/')) return null;
  return normalizeAccessCode(p);
}

/// The QR payload for an access code: `https://mudarris.online/k/XXXX-XXXX-XXXX`.
/// Expects a normalised 12-char code (see [formatAccessCode]).
String accessCodeQrPayload(String code) =>
    '$accessCodeQrBase${formatAccessCode(code)}';

/// 8 random alphabet chars printed on a student's card (`generateCardCode`); 256 is a multiple of
/// 32, so `& 31` of a random byte is unbiased.
String newCardCode() => String.fromCharCodes([
  for (var i = 0; i < _cardLen; i++)
    crockfordAlphabet.codeUnitAt(_random.nextInt(256) & 31),
]);

/// Exactly 8 upper-case alphabet chars (`/^[0-9A-HJKMNP-TV-Z]{8}$/`).
bool isCardCode(String s) => _cardRe.hasMatch(s);
