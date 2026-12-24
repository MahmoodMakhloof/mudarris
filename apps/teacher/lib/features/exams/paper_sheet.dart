import 'package:flutter/painting.dart' show TextDirection;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart' show readingDirection;

/// The printed letters of the options, and those of an English paper.
const kOptionLetters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و'];
const kLatinOptionLetters = ['A', 'B', 'C', 'D', 'E', 'F'];

/// Whether most of the questions are read from the left: the paper is an English one, and so are its letters.
bool paperReadsLeft(ExamQuestionFile file) {
  final texts = [
    for (final q in file.questions)
      if ((q.text ?? q.textAr ?? '').trim() case final t when t.isNotEmpty) t,
  ];
  final left = texts
      .where((t) => readingDirection(t) == TextDirection.ltr)
      .length;
  return left * 2 > texts.length;
}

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

/// The letter of printed model [model] (from 1): the one on the paper and on the answer sheet.
String modelLetter(int model, {bool latin = false}) => latin
    ? String.fromCharCode(0x40 + model)
    : kOptionLetters[(model - 1) % kOptionLetters.length];

/// The most models an exam is printed in: more cost paper and stop nobody.
const kMostPaperModels = 4;

/// How many orders an exam can be printed in: 1 when everybody has the same paper, [kMostPaperModels] when only the order
/// changes, 0 when students get different questions and each needs their own.
int paperModelsOf(ExamRow exam, ExamQuestionFile file) {
  final s = exam.settings;
  if (!sameQuestionsForAll(s, file.toFrozen())) return 0;
  return s.shuffleQuestions || s.shuffleOptions ? kMostPaperModels : 1;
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

  /// The paper of [studentId], or of printed model [model] (from 1) whoever has it.
  factory PaperSheet.build({
    required ExamRow exam,
    required ExamQuestionFile file,
    required String studentId,
    int? model,
  }) {
    // The server builds paper sets for attempt 0.
    final set = studentQuestionSet(
      settings: exam.settings,
      questions: file.toFrozen(),
      studentId: model == null ? studentId : paperModelSeed(exam.id, model),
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
