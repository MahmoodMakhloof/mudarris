import 'package:mudarris_api/mudarris_api.dart';

/// The printed letters of the options.
const kOptionLetters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و'];

/// One question of a student's printed sheet, in sheet order.
class PaperQuestion {
  const PaperQuestion({
    required this.number,
    required this.question,
    required this.optionOrder,
    required this.bonus,
  });

  /// 1-based number on the sheet (bonus questions continue the count).
  final int number;
  final ExamFileQuestion question;

  /// Printed position -> original option index; null when the options are not
  /// shuffled (or are printed in the image).
  final List<int>? optionOrder;
  final bool bonus;

  int get optionCount => question.optionCount ?? question.options?.length ?? 0;

  /// The original option index of printed position [position].
  int originalOf(int position) =>
      optionOrder == null ? position : optionOrder![position];

  /// The printed position of original option [original] (null when unmapped).
  int? printedOf(int original) {
    final o = optionOrder;
    if (o == null) return original;
    final i = o.indexOf(original);
    return i < 0 ? null : i;
  }
}

/// What the paper screen shows for one student: the deterministic question set
/// (the algorithm of the API, ported in `mudarris_api`), its model number and the
/// totals the typed-score checks need.
class PaperSheet {
  const PaperSheet({
    required this.modelNumber,
    required this.questions,
    required this.total,
    required this.hasEssays,
  });

  factory PaperSheet.build({
    required ExamRow exam,
    required ExamQuestionFile file,
    required String studentId,
  }) {
    // The server builds paper sets for attempt 0.
    final set = studentQuestionSet(
      settings: exam.settings,
      questions: file.toFrozen(),
      studentId: studentId,
      attempt: 0,
    );
    final byId = {for (final q in file.questions) q.id: q};
    final shown = <PaperQuestion>[];
    var n = 0;
    for (final id in [...set.questionIds, ...set.bonusIds]) {
      final q = byId[id];
      if (q == null) continue;
      shown.add(
        PaperQuestion(
          number: ++n,
          question: q,
          optionOrder: set.optionOrder[id],
          bonus: set.bonusIds.contains(id),
        ),
      );
    }
    // Like the server: the total counts the set's non-bonus questions, cancelled
    // ones included (they award full marks, R8).
    var total = 0;
    for (final id in set.questionIds) {
      final q = byId[id];
      if (q != null) total += q.marks.hundredths;
    }
    return PaperSheet(
      modelNumber: set.modelNumber,
      questions: shown,
      total: Marks(total),
      hasEssays: shown.any(
        (p) => p.question.type == QuestionType.essay && !p.question.cancelled,
      ),
    );
  }

  final int modelNumber;
  final List<PaperQuestion> questions;
  final Marks total;

  /// Whether the set holds an uncancelled essay (a typed score is then refused).
  final bool hasEssays;
}
