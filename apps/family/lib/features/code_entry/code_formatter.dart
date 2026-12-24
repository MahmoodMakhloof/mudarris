import 'package:flutter/services.dart';
import 'package:mudarris_api/mudarris_api.dart';

final _keep = RegExp('[A-Z0-9]');

/// Formats the access-code field as `XXXX-XXXX-XXXX` while typing: Arabic-Indic
/// digits become Western, letters upper-case, punctuation and spaces are
/// dropped, and the code is capped at 12 characters. Parsing stays with
/// `normalizeAccessCode` (I/L/O are kept as typed; the server maps them).
class AccessCodeFormatter extends TextInputFormatter {
  const AccessCodeFormatter();

  static String _clean(String s) => [
    for (final ch in normalizeDigits(s).toUpperCase().split(''))
      if (_keep.hasMatch(ch)) ch,
  ].join();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var raw = newValue.text;
    // A pasted link (`https://mudarris.online/parent#...`) is reduced to its code.
    if (raw.contains('/')) {
      final fromUrl = accessCodeFromQr(normalizeDigits(raw));
      if (fromUrl != null) raw = fromUrl;
    }
    final sel = newValue.selection.baseOffset.clamp(0, raw.length);
    final chars = _clean(raw).length > 12
        ? _clean(raw).substring(0, 12)
        : _clean(raw);
    final before = _clean(raw.substring(0, sel));
    final cursorChars = before.length > chars.length
        ? chars.length
        : before.length;
    final b = StringBuffer();
    var cursor = 0;
    for (var i = 0; i < chars.length; i++) {
      if (i > 0 && i % 4 == 0) b.write('-');
      b.write(chars[i]);
      if (i < cursorChars) cursor = b.length;
    }
    return TextEditingValue(
      text: b.toString(),
      selection: TextSelection.collapsed(offset: cursor),
    );
  }
}
