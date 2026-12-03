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

/// `7.50 / 10.00`.
String scoreLine(ExamResultRow r) =>
    '${r.effectiveScore.toWire()} / ${r.totalMarks.toWire()}';

/// `85.00%`.
String percentLine(Marks percentage) => '${percentage.toWire()}%';

/// Whether every essay of the result is graded and it is not approved yet.
bool readyToApprove(ExamResultRow r) =>
    r.essaysTotal > 0 &&
    r.essaysGraded == r.essaysTotal &&
    r.essayState != EssayState.approved;

/// Student names by id from the students feed (a missing student is `طالب محذوف`).
Map<String, String> studentNames(List<StudentEntry> list) => {
  for (final e in list) e.student.id: e.student.name,
};

const kUnknownStudentAr = 'طالب محذوف';
