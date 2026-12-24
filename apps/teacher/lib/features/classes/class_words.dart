import 'package:mudarris_api/mudarris_api.dart';

import '../../core/day_label.dart';
import '../../core/tenant_clock.dart';
import '../../core/time_label.dart';
import '../../data/repos/classes_repository.dart';

/// The timetable of [g] as the shared rule takes it.
List<WeekSlot> weekOf(GroupRow g) => [
  for (final s in g.schedule)
    (
      day: s.day,
      time: s.time,
      durationMinutes: s.durationMinutes,
      location: s.location,
    ),
];

/// The changes of plan among [days].
List<ClassChange> changesOf(Iterable<ClassDayEntry> days) => [
  for (final e in days) ?e.row.change,
];

/// Another of the teacher's groups that has a class while [group] would: its name and hour, or null.
String? busyWith(
  Iterable<GroupRow> groups,
  Iterable<ClassDayEntry> changes, {
  required GroupRow group,
  required String date,
  required String time,
  int? minutes,
}) {
  final start = HeldClass.minutesOf(time);
  final usual = group.schedule.firstOrNull?.durationMinutes ?? 60;
  final end = start + (minutes ?? usual);
  for (final g in groups) {
    if (g.id == group.id || g.status != GroupStatus.active) continue;
    final own = changesOf(changes.where((e) => e.row.groupId == g.id));
    for (final c in classesOn(date, weekOf(g), own)) {
      if (c.startMinute < end && start < c.endMinute) {
        return '${g.name}، ${timeLabelAr(c.time)}';
      }
    }
  }
  return null;
}

/// A class on the list of the ones to come: as it is held, or one of the timetable that will not be.
class ComingClass {
  const ComingClass({
    required this.date,
    required this.time,
    this.held,
    this.change,
  });

  final String date;

  /// `HH:MM`: when it is held, or was going to be.
  final String time;

  /// Null for one that was cancelled or moved away.
  final HeldClass? held;
  final ClassChange? change;
}

/// The classes of [g] from now on for [days] days, the ones cancelled or moved away in their places.
List<ComingClass> comingClasses(
  GroupRow g,
  List<ClassChange> changes, {
  required String today,
  required int minute,
  int days = 28,
}) {
  final week = weekOf(g);
  final away = {
    for (final c in changes)
      if (c.plan == ClassPlan.cancelled || c.plan == ClassPlan.moved) c.date: c,
  };
  return [
    for (var i = 0; i <= days; i++)
      ...() {
        final date = addDays(today, i);
        return [
          if (away[date] case final c?)
            for (final s in week)
              if (s.day == weekdayKeyOf(date))
                ComingClass(date: date, time: s.time, change: c),
          for (final h in classesOn(date, week, changes))
            if (i > 0 || h.endMinute > minute)
              ComingClass(date: date, time: h.time, held: h, change: h.change),
        ]..sort((a, b) => a.time.compareTo(b.time));
      }(),
  ];
}

/// `السبت 26 ديسمبر، 5:00 م`.
String classWhen(String date, String time) =>
    '${dayLabelAr(date)}، ${timeLabelAr(time)}';

/// What became of a class, after its own day: `اتلغت`, `اتنقلت ليوم الأحد 27 ديسمبر، 6:30 م`.
String changeLineAr(ClassChange c) => switch (c.plan) {
  ClassPlan.cancelled => 'اتلغت',
  ClassPlan.moved when c.newDate == c.date =>
    'بقت الساعة ${timeLabelAr(c.newTime!)}',
  ClassPlan.moved => 'اتنقلت ليوم ${classWhen(c.newDate!, c.newTime!)}',
  ClassPlan.extra => 'حصة زيادة',
  ClassPlan.unknown => 'ميعادها اتغيّر',
};

/// The change in words, for the group's own chat.
String changeMessage(GroupRow g, ClassChange c) {
  final day = dayLabelAr(c.date);
  final at = c.newTime == null ? '' : ' الساعة ${timeLabelAr(c.newTime!)}';
  return [
    g.name,
    switch (c.plan) {
      ClassPlan.cancelled => 'حصة $day اتلغت.',
      ClassPlan.moved when c.newDate == c.date => 'حصة $day بقت$at.',
      ClassPlan.moved => 'حصة $day بقت يوم ${dayLabelAr(c.newDate!)}$at.',
      ClassPlan.extra => 'فيه حصة زيادة يوم $day$at.',
      ClassPlan.unknown => 'ميعاد حصة $day اتغيّر.',
    },
    ?c.note,
  ].join('\n');
}

/// What was taught and the homework, for the group's own chat.
String classMessage(
  GroupRow g,
  String date, {
  String topic = '',
  String homework = '',
}) => [
  g.name,
  'حصة ${dayLabelAr(date)}',
  if (topic.trim().isNotEmpty) 'اتشرح: ${topic.trim()}',
  if (homework.trim().isNotEmpty) 'الواجب: ${homework.trim()}',
].join('\n');

/// Opens WhatsApp on its own list of chats with [text] written: the teacher picks the group.
Uri chatPickerUri(String text) =>
    Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}');

/// The last day before [date] with something taught, and with homework: where the group stopped, and what it owes.
({ClassDayRow? topic, ClassDayRow? homework}) lastBefore(
  Iterable<ClassDayEntry> days,
  String date,
) {
  ClassDayRow? topic, homework;
  for (final e in days) {
    final r = e.row;
    if (r.date.compareTo(date) >= 0) continue;
    if (r.topic != null && (topic?.date ?? '').compareTo(r.date) < 0) topic = r;
    if (r.homework != null && (homework?.date ?? '').compareTo(r.date) < 0) {
      homework = r;
    }
  }
  return (topic: topic, homework: homework);
}

/// The lessons of a group's grade to pick from, starting after the last one taught.
List<String> nextLessons(
  Iterable<LessonRow> lessons,
  GroupRow g, {
  String? after,
}) {
  final own =
      [
        for (final l in lessons)
          if (l.stage == g.stage &&
              (l.gradeYear == null || l.gradeYear == g.gradeYear))
            l,
      ]..sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        return byOrder != 0 ? byOrder : a.name.compareTo(b.name);
      });
  final names = {for (final l in own) l.name}.toList();
  final at = names.indexOf(after ?? '');
  return [...names.skip(at + 1), ...names.take(at + 1)];
}
