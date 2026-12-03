import '../../core/dates.dart' show arabicMonths;

/// `استفسار عن حساب <student> لشهر <month>`.
String contactText(String studentName, String month) =>
    'استفسار عن حساب $studentName لشهر $month';

/// `https://wa.me/20…?text=…` (no query when [text] is null) for an Egyptian number, or null when [phone] is
/// missing or is not a plausible Egyptian number. `01012345678` becomes
/// `201012345678` (E.164 without the plus); `+20…` / `0020…` / `20…` are
/// accepted as they are. The text is percent-encoded.
String? waMeUrl(String? phone, [String? text]) {
  if (phone == null) return null;
  var d = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.startsWith('00')) d = d.substring(2);
  if (d.startsWith('20') && d.length == 12) {
    // already international
  } else if (d.startsWith('0') && d.length == 11) {
    d = '20${d.substring(1)}';
  } else if (d.length == 10 && d.startsWith('1')) {
    d = '20$d';
  } else {
    return null;
  }
  if (text == null) return 'https://wa.me/$d';
  return 'https://wa.me/$d?text=${Uri.encodeComponent(text)}';
}

/// `2026-12` -> `ديسمبر` (the server's month string, never the device clock).
String monthNameOf(String month) {
  final m = RegExp(r'^\d{4}-(\d{2})').firstMatch(month);
  final i = m == null ? 0 : int.parse(m.group(1)!);
  return i >= 1 && i <= 12 ? arabicMonths[i - 1] : month;
}
