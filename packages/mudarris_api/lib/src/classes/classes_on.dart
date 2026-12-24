import '../core/dates.dart';
import '../feed/feed_json.dart';

/// How a class is not as the timetable says.
enum ClassPlan implements WireEnum {
  cancelled('cancelled'),
  moved('moved'),
  extra('extra'),
  unknown('');

  const ClassPlan(this.wire);
  @override
  final String wire;
}

/// One class that is not held as the timetable says (`class.plan` in docs/SYNC_PROTOCOL.md).
class ClassChange {
  const ClassChange({
    required this.date,
    required this.plan,
    this.newDate,
    this.newTime,
    this.durationMinutes,
    this.note,
  });

  ClassChange.fromJson(Map<String, dynamic> j)
    : date = j['date'] as String,
      plan = decodeEnum(ClassPlan.values, j['plan'], ClassPlan.unknown),
      newDate = j['newDate'] as String?,
      newTime = j['newTime'] as String?,
      durationMinutes = j['durationMinutes'] as int?,
      note = j['note'] as String?;

  /// The change in [j], or null when its `plan` is null.
  static ClassChange? of(Map<String, dynamic> j) =>
      j['plan'] == null ? null : ClassChange.fromJson(j);

  /// The day the timetable has the class, or the day of an extra one.
  final String date;
  final ClassPlan plan;

  /// Of a moved class: the day it is held instead, which can be the same.
  final String? newDate;

  /// `HH:MM`, of a moved or an extra class.
  final String? newTime;

  /// Null when it is as long as usual.
  final int? durationMinutes;

  /// Told to the families.
  final String? note;

  /// The day it is really held; null when it is not.
  String? get heldOn => switch (plan) {
    ClassPlan.moved => newDate,
    ClassPlan.extra => date,
    _ => null,
  };
}

/// One weekly slot of a timetable.
typedef WeekSlot = ({
  String day,
  String time,
  int durationMinutes,
  String? location,
});

/// A class as it is held.
class HeldClass {
  const HeldClass({
    required this.date,
    required this.time,
    required this.durationMinutes,
    this.location,
    this.change,
  });

  /// `YYYY-MM-DD`.
  final String date;

  /// `HH:MM`.
  final String time;
  final int durationMinutes;
  final String? location;

  /// Why it is not in the timetable; null when it is.
  final ClassChange? change;

  int get startMinute => minutesOf(time);
  int get endMinute => startMinute + durationMinutes;

  /// Minutes from midnight to `HH:MM`.
  static int minutesOf(String time) {
    final p = time.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }
}

const _days = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];

DateTime _utc(String date) => DateTime.parse('${date}T00:00:00Z');

/// The timetable's name of [date]'s weekday: `saturday`…
String weekdayKeyOf(String date) => _days[_utc(date).weekday - 1];

/// The usual length when nothing says another.
const _usualMinutes = 60;

/// The classes a group has on [date], by hour: the slots of its weekday, without the ones cancelled or moved away, with the
/// ones moved to it and the extra ones. The only place this rule is written; the server states it in `class.plan`.
List<HeldClass> classesOn(
  String date,
  List<WeekSlot> week,
  List<ClassChange> changes,
) {
  List<WeekSlot> slots(String d) => [
    for (final s in week)
      if (s.day == weekdayKeyOf(d)) s,
  ];
  final gone = changes.any(
    (c) =>
        c.date == date &&
        (c.plan == ClassPlan.cancelled || c.plan == ClassPlan.moved),
  );
  return [
    if (!gone)
      for (final s in slots(date))
        HeldClass(
          date: date,
          time: s.time,
          durationMinutes: s.durationMinutes,
          location: s.location,
        ),
    for (final c in changes)
      if (c.heldOn == date && c.newTime != null)
        () {
          // It is the class of its old day, or of any day for one more: as long as that, in the same place.
          final like = slots(c.date).firstOrNull ?? week.firstOrNull;
          return HeldClass(
            date: date,
            time: c.newTime!,
            durationMinutes:
                c.durationMinutes ?? like?.durationMinutes ?? _usualMinutes,
            location: like?.location,
            change: c,
          );
        }(),
  ]..sort((a, b) => a.time.compareTo(b.time));
}

/// The class that is on or comes next, from [today] at [minute] of the day, at most [days] days ahead.
HeldClass? nextClass({
  required String today,
  required int minute,
  required List<WeekSlot> week,
  required List<ClassChange> changes,
  int days = 14,
}) {
  for (var i = 0; i <= days; i++) {
    final date = ymd(_utc(today).add(Duration(days: i)));
    for (final c in classesOn(date, week, changes)) {
      if (i > 0 || c.endMinute > minute) return c;
    }
  }
  return null;
}
