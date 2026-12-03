import 'package:mudarris_api/mudarris_api.dart';

final _marksText = RegExp(r'^\d{1,4}(\.\d{1,2})?$');

/// Marks as a teacher types them: Arabic-Indic and Persian digits and the Arabic
/// decimal separator `٫` are accepted (seven-and-a-half typed in Arabic is `7.50`). Never goes through `double`.
/// Null for anything the API's marks rule refuses: empty, negative, a sign, a
/// thousands separator, more than two decimals or more than 9999.99.
Marks? parseMarksInput(String? text) {
  if (text == null) return null;
  final t = normalizeDigits(text).trim();
  if (!_marksText.hasMatch(t)) return null;
  return Marks.parse(t);
}
