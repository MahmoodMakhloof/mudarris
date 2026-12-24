import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/students_repository.dart';

String resultStatusLabel(ResultStatus? s) => switch (s) {
  ResultStatus.inProgress => 'بيحل',
  ResultStatus.submitted => 'سلّم',
  ResultStatus.timedOut => 'الوقت خلص',
  ResultStatus.blocked => 'اتمنع',
  _ => 'لسه',
};

MdPillTone resultStatusTone(ResultStatus? s) => switch (s) {
  ResultStatus.submitted => MdPillTone.ok,
  ResultStatus.timedOut => MdPillTone.warn,
  ResultStatus.blocked => MdPillTone.warn,
  _ => MdPillTone.neutral,
};

/// A paper sheet that is still local has no total (the feed fills it in after
/// the ack, R13): `totalMarks` is 0 and so is the percentage.
bool totalUnknown(ExamResultRow r) =>
    r.source == ResultSource.paper && r.totalMarks.hundredths == 0;

/// `7.5`: marks and percentages without trailing zeros.
String markText(Marks m) => m.hundredths % 100 == 0
    ? '${m.hundredths ~/ 100}'
    : m.toWire().replaceAll(RegExp(r'0+$'), '');

/// `7.5/10`; for a local paper sheet with an unknown total just the typed
/// score, or `—` when none was typed (never a misleading `0/0`).
String scoreLine(ExamResultRow r) {
  if (totalUnknown(r)) {
    return r.effectiveScore.hundredths > 0 ? markText(r.effectiveScore) : '—';
  }
  // No spaces: «17 / 20» is laid out right to left and reads «20 / 17».
  return '${markText(r.effectiveScore)}/${markText(r.totalMarks)}';
}

/// `7.5/10 · 75%`, without the percentage while the total is unknown.
String resultSummaryLine(ExamResultRow r) => totalUnknown(r)
    ? scoreLine(r)
    : '${scoreLine(r)} · ${percentLine(r.percentage)}';

/// `85%`, `87.5%`.
String percentLine(Marks percentage) => '${markText(percentage)}%';

/// Whether the result waits for the teacher's word: its essays are all marked, and what he gave them is not approved yet.
/// Without essays nothing waits: the family sees the result as soon as the exam ends, so there is nothing to ask him.
bool readyToApprove(ExamResultRow r) =>
    r.status != ResultStatus.inProgress &&
    r.essaysTotal > 0 &&
    r.essaysGraded == r.essaysTotal &&
    r.essayState != EssayState.approved;

/// Student names by id from the students feed (a missing student is `طالب محذوف`).
Map<String, String> studentNames(List<StudentEntry> list) => {
  for (final e in list) e.student.id: e.student.name,
};

const kUnknownStudentAr = 'طالب محذوف';

/// `18 من 20`, without trailing zeros; the bare score while the total is
/// unknown.
String shortScore(ExamResultRow r) => totalUnknown(r)
    ? scoreLine(r)
    : '${markText(r.effectiveScore)} من ${markText(r.totalMarks)}';

/// `90%`, rounded.
String percentShort(ExamResultRow r) =>
    totalUnknown(r) ? '' : '${(r.percentage.hundredths / 100).round()}%';
