import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/dates.dart';
import '../../core/labels.dart' show classFrom, classHomework;
import '../../data/keyring_store.dart';
import '../../features/home/home_sections.dart' show homeworkLabel;
import '../month/month_data.dart';
import '../month/month_tab.dart';

const homeworkPath = '/family/homework';

DayTone homeworkDayTone(FamilyHomeworkStatus s) => switch (s) {
  FamilyHomeworkStatus.done => DayTone.good,
  FamilyHomeworkStatus.notDone => DayTone.bad,
  FamilyHomeworkStatus.late => DayTone.mid,
  FamilyHomeworkStatus.notSubmitted ||
  FamilyHomeworkStatus.unknown => DayTone.neutral,
};

const _order = [
  FamilyHomeworkStatus.done,
  FamilyHomeworkStatus.notDone,
  FamilyHomeworkStatus.late,
  FamilyHomeworkStatus.notSubmitted,
];

/// Notes are dropped here unless [parent]: a student render never has them.
MonthData homeworkMonthData(Map<String, dynamic> json, {required bool parent}) {
  final m = HomeworkMonth.fromJson(json);
  return MonthData(
    month: m.month,
    today: m.today,
    days: [
      for (final d in m.days)
        DayMark(
          date: d.date,
          label: homeworkLabel(d.status),
          tone: homeworkDayTone(d.status),
          notes: parent ? d.notes : null,
          words: [if (d.homework != null) (classHomework, d.homework!)],
        ),
    ],
    ask: switch (m.due) {
      final due? => (
        '$classFrom ${weekdayOf(due.date)} ${dayMonth(due.date)}',
        due.homework,
      ),
      null => null,
    },
    counts: [
      for (final s in _order)
        CountItem(
          s.wire,
          homeworkLabel(s),
          m.counts[s] ?? 0,
          homeworkDayTone(s),
        ),
    ],
  );
}

/// `الواجب`.
Widget homeworkTab(KeyEntry entry) => MonthTab(
  key: ValueKey('homework/${entry.entryId}/${entry.scope.wire}'),
  entry: entry,
  path: homeworkPath,
  decode: homeworkMonthData,
  legend: [for (final s in _order) (homeworkLabel(s), homeworkDayTone(s))],
);
