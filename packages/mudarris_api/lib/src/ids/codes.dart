import 'dart:math';

/// Family access codes and student card codes. Mirrors apps/api/src/access-codes/codes.ts and the
/// `cardCode` rule in src/students/student.commands.ts.

/// Crockford base32 (no I, L, O, U).
const crockfordAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

const _codeLen = 12;
const _cardLen = 8;

/// Base of the access-code QR payload (`https://mudarris.online/p#XXXX-XXXX-XXXX`). A phone's own camera opens it: the page
/// says whose code it is and where the app is. What follows the `#` is never sent, so no log has a code in an address.
const accessCodeQrBase = 'https://mudarris.online/p#';

final _strip = RegExp(r'[-\s]');
final _il = RegExp('[IL]');
final _cardRe = RegExp(r'^[0-9A-HJKMNP-TV-Z]{8}$');
// `/p` is the short name of `/parent`: the QR has room for no more.
final _linkRe = RegExp(
  r'^https?://mudarris\.online/(?:p|parent)/?#(?:code=)?([^/?#&]+)$',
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

/// What a link to the parents' page carries (`https://mudarris.online/p#<code>`, or `/parent#<code>` as in a message); null
/// for any other text.
String? codeInLink(String payload) {
  final m = _linkRe.firstMatch(payload.trim());
  if (m == null) return null;
  try {
    return Uri.decodeComponent(m.group(1)!);
  } catch (_) {
    // Malformed escapes (`#%ZZ`: ArgumentError) or invalid UTF-8 (`#%FF`: FormatException).
    return null;
  }
}

/// The access code in a scanned QR or a pasted link ([codeInLink]; any case, with or without dashes), or a bare formatted or
/// raw code. Null if the payload holds no valid code.
String? accessCodeFromQr(String payload) {
  final link = codeInLink(payload);
  if (link != null) return normalizeAccessCode(link);
  if (payload.contains('/')) return null;
  return normalizeAccessCode(payload);
}

/// The QR payload for an access code: `https://mudarris.online/p#XXXX-XXXX-XXXX`.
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
