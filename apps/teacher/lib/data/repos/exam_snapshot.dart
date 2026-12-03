import 'package:mudarris_api/mudarris_api.dart';

import 'exams_repository.dart' show ExamQuestionPick;

/// An exam's frozen question snapshot read back as bank picks.
class SnapshotPicks {
  const SnapshotPicks(
    this.picks, {
    required this.regraded,
    required this.unmapped,
  });

  /// In exam order, with the frozen marks and bonus flag.
  final List<ExamQuestionPick> picks;

  /// The snapshot shows answer-key fixes (`exam.regrade`): a cancelled question, or a
  /// key that differs from the bank row's. The server writes no readable regrade audit,
  /// so this is inferred.
  final bool regraded;

  /// Snapshot questions with no live bank row (deleted); they cannot be re-sent.
  final int unmapped;
}

bool _sameList<T>(List<T>? a, List<T>? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Maps the snapshot's questions back to [bank] rows through [examQuestionId].
SnapshotPicks picksFromSnapshot(
  String examId,
  ExamQuestionFile file,
  List<QuestionRow> bank,
) {
  final byExamId = {for (final q in bank) examQuestionId(examId, q.id): q};
  final picks = <ExamQuestionPick>[];
  var regraded = false;
  var unmapped = 0;
  for (final q in file.questions) {
    if (q.cancelled) regraded = true;
    final row = byExamId[q.id];
    if (row == null) {
      unmapped++;
      continue;
    }
    if (!_sameList(q.correctOptions, row.correctOptions) ||
        !_sameList(q.acceptedAnswers, row.acceptedAnswers)) {
      regraded = true;
    }
    picks.add(ExamQuestionPick(row.id, marks: q.marks, bonus: q.isBonus));
  }
  return SnapshotPicks(picks, regraded: regraded, unmapped: unmapped);
}
