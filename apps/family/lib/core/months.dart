// Month arithmetic on the server's `YYYY-MM` / `YYYY-MM-DD` strings. Nothing
// here reads the device clock: the current month is whatever `today` says.

/// The first month the server accepts.
const minMonth = '2020-01';

/// `2026-12` shifted by [delta] months.
String shiftMonth(String month, int delta) {
  final y = int.parse(month.substring(0, 4));
  final m = int.parse(month.substring(5, 7));
  final idx = y * 12 + (m - 1) + delta;
  final ny = idx ~/ 12;
  final nm = idx % 12 + 1;
  return '${ny.toString().padLeft(4, '0')}-${nm.toString().padLeft(2, '0')}';
}

/// The last month the server accepts: its current month plus 2.
String maxMonthFor(String today) => shiftMonth(today.substring(0, 7), 2);

/// Days in a `YYYY-MM` month.
int daysInMonth(String month) {
  final y = int.parse(month.substring(0, 4));
  final m = int.parse(month.substring(5, 7));
  return DateTime.utc(y, m + 1, 0).day;
}

/// Columns before day 1 in a Saturday-first week.
int leadingBlanks(String month) {
  final y = int.parse(month.substring(0, 4));
  final m = int.parse(month.substring(5, 7));
  return (DateTime.utc(y, m, 1).weekday + 1) % 7;
}
