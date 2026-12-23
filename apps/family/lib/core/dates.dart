import 'package:mudarris_api/mudarris_api.dart';

/// Date text from the server's `YYYY-MM-DD` / `YYYY-MM` strings only. Nothing
/// here reads the device clock: "today" is whatever the server said, so a device
/// with a wrong clock shows what the teacher sees.

const arabicMonths = [
  'يناير',
  'فبراير',
  'مارس',
  'أبريل',
  'مايو',
  'يونيو',
  'يوليو',
  'أغسطس',
  'سبتمبر',
  'أكتوبر',
  'نوفمبر',
  'ديسمبر',
];

/// Index 0 is Monday (`DateTime.monday - 1`).
const _weekdaysByDart = [
  'الاثنين',
  'الثلاثاء',
  'الأربعاء',
  'الخميس',
  'الجمعة',
  'السبت',
  'الأحد',
];

String weekdayName(FamilyWeekday d, {String? raw}) => switch (d) {
  FamilyWeekday.saturday => 'السبت',
  FamilyWeekday.sunday => 'الأحد',
  FamilyWeekday.monday => 'الاثنين',
  FamilyWeekday.tuesday => 'الثلاثاء',
  FamilyWeekday.wednesday => 'الأربعاء',
  FamilyWeekday.thursday => 'الخميس',
  FamilyWeekday.friday => 'الجمعة',
  FamilyWeekday.unknown => raw ?? '',
};

final _dateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');
final _monthRe = RegExp(r'^(\d{4})-(\d{2})$');

({int y, int m, int d})? _parse(String iso) {
  final m = _dateRe.firstMatch(iso);
  if (m == null) return null;
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
  return (y: y, m: mo, d: d);
}

/// `2026-12` -> `ديسمبر 2026`. Anything else comes back unchanged.
String monthYear(String month) {
  final m = _monthRe.firstMatch(month);
  if (m == null) return month;
  final mo = int.parse(m.group(2)!);
  if (mo < 1 || mo > 12) return month;
  return '${arabicMonths[mo - 1]} ${m.group(1)}';
}

/// `2026-12-10` -> `10 ديسمبر`.
String dayMonth(String iso) {
  final p = _parse(iso);
  return p == null ? iso : '${p.d} ${arabicMonths[p.m - 1]}';
}

/// `2026-12-10` -> `10 ديسمبر 2026`.
String fullDate(String iso) {
  final p = _parse(iso);
  return p == null ? iso : '${p.d} ${arabicMonths[p.m - 1]} ${p.y}';
}

/// `2026-12-10` -> `الخميس`.
String weekdayOf(String iso) {
  final p = _parse(iso);
  if (p == null) return '';
  return _weekdaysByDart[DateTime.utc(p.y, p.m, p.d).weekday - 1];
}

/// `2026-12-10` -> `الخميس 10 ديسمبر 2026`.
String longDate(String iso) {
  final p = _parse(iso);
  return p == null ? iso : '${weekdayOf(iso)} ${fullDate(iso)}';
}

/// `16:00` -> `4:00 م` (Western digits).
String time12(String hhmm) {
  final p = hhmm.split(':');
  final h = int.tryParse(p.first);
  if (h == null || p.length < 2) return hhmm;
  return '${h % 12 == 0 ? 12 : h % 12}:${p[1]} ${h < 12 ? 'ص' : 'م'}';
}
