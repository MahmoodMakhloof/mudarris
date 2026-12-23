const _days = [
  'الاثنين',
  'الثلاثاء',
  'الأربعاء',
  'الخميس',
  'الجمعة',
  'السبت',
  'الأحد',
];

const kMonthsAr = [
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

/// `2026-12-05` -> `السبت 5 ديسمبر` (the input is returned when it is not a
/// date).
String dayLabelAr(String date) {
  final d = DateTime.tryParse('${date}T00:00:00Z');
  if (d == null) return date;
  return '${_days[d.weekday - 1]} ${d.day} ${kMonthsAr[d.month - 1]}';
}
