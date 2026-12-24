import 'package:mudarris_api/mudarris_api.dart';

import '../../core/dates.dart';
import '../../core/labels.dart';

/// The timetable of [s] as the shared rule takes it: the group's, or their own when they learn alone.
List<WeekSlot> weekOf(FamilyStudent s) => [
  for (final x in s.group?.schedule ?? s.privateSchedule ?? const [])
    (
      day: x.day.wire,
      time: x.time,
      durationMinutes: x.durationMinutes,
      location: x.location,
    ),
];

/// The phone's clock: only for which class comes next, which has to be right also for an answer that was kept from yesterday.
/// Every other date here is the server's. Tests set it.
DateTime Function() phoneClock = DateTime.now;

/// The day to count classes from: the server's [today], or the phone's own day when that is later, so an answer that waited
/// on the phone does not say yesterday's class is next. A clock that is far off is not believed.
String dayToCountFrom(String today, DateTime now) {
  final own = ymd(now);
  final limit = ymd(
    DateTime.parse('${today}T00:00:00Z').add(const Duration(days: 14)),
  );
  return own.compareTo(today) > 0 && own.compareTo(limit) <= 0 ? own : today;
}

/// The class that is on or comes next.
HeldClass? nextClassOf(
  FamilyStudent s,
  List<ClassChange> changes, {
  required String today,
  required DateTime now,
}) {
  final from = dayToCountFrom(today, now);
  return nextClass(
    today: from,
    minute: ymd(now) == from ? now.hour * 60 + now.minute : 0,
    week: weekOf(s),
    changes: changes,
  );
}

/// `النهارده`, `بكرة`, or the day by its name and date.
String nearDay(String date, String today) {
  final tomorrow = ymd(
    DateTime.parse('${today}T00:00:00Z').add(const Duration(days: 1)),
  );
  return date == today
      ? classToday
      : date == tomorrow
      ? classTomorrow
      : '${weekdayOf(date)} ${dayMonth(date)}';
}

/// `السبت 26 ديسمبر`.
String _day(String date) => '${weekdayOf(date)} ${dayMonth(date)}';

/// What became of a class: `حصة السبت 26 ديسمبر اتلغت`.
String changeSentence(ClassChange c) => switch (c.plan) {
  ClassPlan.cancelled => 'حصة ${_day(c.date)} اتلغت',
  ClassPlan.moved when c.newDate == c.date =>
    'حصة ${_day(c.date)} بقت الساعة ${time12(c.newTime!)}',
  ClassPlan.moved =>
    'حصة ${_day(c.date)} بقت ${_day(c.newDate!)}، ${time12(c.newTime!)}',
  ClassPlan.extra => 'حصة زيادة ${_day(c.date)}، ${time12(c.newTime!)}',
  ClassPlan.unknown => 'ميعاد حصة ${_day(c.date)} اتغيّر',
};
