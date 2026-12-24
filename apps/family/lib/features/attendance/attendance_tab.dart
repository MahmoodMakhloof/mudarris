import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/labels.dart';
import '../../data/keyring_store.dart';
import '../../features/home/home_sections.dart' show attendanceLabel;
import '../month/month_data.dart';
import '../month/month_tab.dart';

const attendancePath = '/family/attendance';

DayTone attendanceDayTone(FamilyAttendanceStatus s) => switch (s) {
  FamilyAttendanceStatus.present => DayTone.good,
  FamilyAttendanceStatus.absent => DayTone.bad,
  FamilyAttendanceStatus.late => DayTone.mid,
  FamilyAttendanceStatus.unknown => DayTone.neutral,
};

/// Notes are dropped here unless [parent]: a student render never has them.
MonthData attendanceMonthData(
  Map<String, dynamic> json, {
  required bool parent,
}) {
  final m = AttendanceMonth.fromJson(json);
  return MonthData(
    month: m.month,
    today: m.today,
    days: [
      for (final d in m.days)
        DayMark(
          date: d.date,
          label: attendanceLabel(d.status),
          tone: attendanceDayTone(d.status),
          notes: parent ? d.notes : null,
          words: [
            if (d.topic != null) (classTopic, d.topic!),
            // Whoever was away needs the homework too.
            if (d.homework != null && d.status == FamilyAttendanceStatus.absent)
              (classHomework, d.homework!),
          ],
        ),
    ],
    counts: [
      for (final s in const [
        FamilyAttendanceStatus.present,
        FamilyAttendanceStatus.absent,
        FamilyAttendanceStatus.late,
      ])
        CountItem(
          s.wire,
          attendanceLabel(s),
          m.counts[s] ?? 0,
          attendanceDayTone(s),
        ),
    ],
  );
}

/// `الحضور`.
Widget attendanceTab(KeyEntry entry) => MonthTab(
  key: ValueKey('attendance/${entry.entryId}/${entry.scope.wire}'),
  entry: entry,
  path: attendancePath,
  decode: attendanceMonthData,
  legend: [
    (attendancePresent, DayTone.good),
    (attendanceAbsent, DayTone.bad),
    (attendanceLate, DayTone.mid),
  ],
);
