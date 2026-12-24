import 'package:mudarris_api/mudarris_api.dart';

import '../../core/egypt_defaults.dart';
import '../../core/time_label.dart';

/// Arabic day names for the schedule keys.
const Map<String, String> kDayLabels = {
  'saturday': 'السبت',
  'sunday': 'الأحد',
  'monday': 'الاثنين',
  'tuesday': 'الثلاثاء',
  'wednesday': 'الأربعاء',
  'thursday': 'الخميس',
  'friday': 'الجمعة',
};

const Map<String, String> kStageLabels = {
  'primary': 'الابتدائية',
  'preparatory': 'الإعدادية',
  'secondary': 'الثانوية',
};

/// `السبت 5:00 م` classes joined by `، `. Days that meet at one hour share it: `السبت والثلاثاء 5:00 م`.
String scheduleSummary(List<ScheduleItem> items) {
  final byTime = <String, List<String>>{};
  for (final i in items) {
    (byTime[i.time] ??= []).add(kDayLabels[i.day] ?? i.day);
  }
  return [
    for (final e in byTime.entries)
      '${joinDaysAr(e.value)} ${timeLabelAr(e.key)}',
  ].join('، ');
}

/// `السبت والاثنين والأربعاء`.
String joinDaysAr(List<String> days) => days.join(' و');

/// `24` students, or `24 من 30` when the group has a limit.
String placesAr(int students, int? limit) =>
    limit == null ? '$students' : '$students من $limit';

/// As many students as the teacher's limit, or more.
bool isFull(int students, int? limit) => limit != null && students >= limit;

/// A name for a new group from what is already chosen, as teachers name them: `تالتة ثانوي، السبت والثلاثاء`. With the
/// hour when [taken] already has that name. Empty until a grade is chosen.
String suggestGroupName(
  String? grade,
  List<ScheduleItem> schedule, {
  Iterable<String> taken = const [],
}) {
  if (grade == null) return '';
  final base = EgyptDefaults.gradeSpoken(grade);
  if (schedule.isEmpty) return base;
  final days = <String>{for (final i in schedule) kDayLabels[i.day] ?? i.day};
  final name = '$base، ${joinDaysAr(days.toList())}';
  return taken.contains(name)
      ? '$name ${timeLabelAr(schedule.first.time)}'
      : name;
}
