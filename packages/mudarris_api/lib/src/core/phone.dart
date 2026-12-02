import 'digits.dart';

/// Canonical Egyptian mobile (`01XXXXXXXXX`), or null for null/blank/invalid.
String? canonicalPhone(String? input) {
  if (input == null) return null;
  var d = normalizeDigits(input).replaceAll(RegExp(r'[\s\-.()]'), '');
  if (d.isEmpty) return null;
  if (d.startsWith('+20')) {
    d = d.substring(3);
  } else if (d.startsWith('0020')) {
    d = d.substring(4);
  } else if (d.startsWith('20') && d.length == 12) {
    d = d.substring(2);
  }
  if (d.length == 10 && d.startsWith('1')) d = '0$d';
  return RegExp(r'^01[0125]\d{8}$').hasMatch(d) ? d : null;
}

bool isValidPhoneInput(String input) => canonicalPhone(input) != null;
