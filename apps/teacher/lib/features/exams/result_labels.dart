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

/// `7.50 / 10.00`; for a local paper sheet with an unknown total just the typed
/// score, or `—` when none was typed (never a misleading `0.00 / 0.00`).
String scoreLine(ExamResultRow r) {
  if (totalUnknown(r)) {
    return r.effectiveScore.hundredths > 0 ? r.effectiveScore.toWire() : '—';
  }
  // No spaces: «17 / 20» is laid out right to left and reads «20 / 17».
  return '${r.effectiveScore.toWire()}/${r.totalMarks.toWire()}';
}

/// `7.50 / 10.00 · 75.00%`, without the percentage while the total is unknown.
String resultSummaryLine(ExamResultRow r) => totalUnknown(r)
    ? scoreLine(r)
    : '${scoreLine(r)} · ${percentLine(r.percentage)}';

/// `85.00%`.
String percentLine(Marks percentage) => '${percentage.toWire()}%';

/// Whether the server would approve this result now: every essay is graded
/// (none at all counts), it is not approved yet, and the student is not still
/// sitting the exam. A result with no essays is approved too: the server stamps
/// it (`approvedAt`) although its `essayState` stays `none`.
bool readyToApprove(ExamResultRow r) =>
    r.status != ResultStatus.inProgress &&
    r.essaysGraded == r.essaysTotal &&
    r.essayState != EssayState.approved &&
    // The server never clears approved_at, so it only tells "approved" apart
    // for results without essays; with essays `essayState` decides.
    (r.essaysTotal > 0 || r.approvedAt == null);

/// Student names by id from the students feed (a missing student is `طالب محذوف`).
Map<String, String> studentNames(List<StudentEntry> list) => {
  for (final e in list) e.student.id: e.student.name,
};

const kUnknownStudentAr = 'طالب محذوف';

String _plain(Marks m) => m.toWire().replaceAll(RegExp(r'\.?0+$'), '');

/// `18 من 20`, without trailing zeros; the bare score while the total is
/// unknown.
String shortScore(ExamResultRow r) => totalUnknown(r)
    ? scoreLine(r)
    : '${_mark(r.effectiveScore)} من ${_mark(r.totalMarks)}';

String _mark(Marks m) =>
    m.hundredths % 100 == 0 ? '${m.hundredths ~/ 100}' : _plain(m);

/// `90%`, rounded.
String percentShort(ExamResultRow r) =>
    totalUnknown(r) ? '' : '${(r.percentage.hundredths / 100).round()}%';
