import 'package:mudarris_api/mudarris_api.dart';

import 'paper_sheet.dart' show kOptionLetters;

/// One question of a student's own paper, and what the student did with it.
class SheetAnswer {
  const SheetAnswer({required this.number, this.question, this.answer});

  /// Its number on this student's paper, the one the student and the family see.
  final int number;

  /// Null when the question file is not on this device.
  final ExamFileQuestion? question;

  /// Null for a question left blank.
  final ResultAnswer? answer;

  bool get blank {
    final a = answer;
    if (a == null) return true;
    return a.selectedOption == null &&
        (a.numericAnswer ?? '').isEmpty &&
        a.numericMarkedCorrect == null &&
        (a.textAnswer ?? '').isEmpty &&
        a.photoIds.isEmpty &&
        a.awardedMarks == null;
  }

  /// What the student put down, in the words of the question.
  String get given {
    final a = answer;
    if (a == null || blank) return 'ما اتحلّش';
    if (a.textAnswer case final text? when text.isNotEmpty) return text;
    if (a.selectedOption case final i?) return optionText(question, i);
    if (a.numericAnswer case final n? when n.isNotEmpty) return n;
    if (a.numericMarkedCorrect case final ok?) {
      return ok ? 'الناتج صح في الورقة' : 'الناتج غلط في الورقة';
    }
    return a.photoIds.isEmpty ? 'الإجابة في الورقة' : 'الإجابة في الصور';
  }

  /// The right answer, to read beside a wrong one (null for an essay, or without the key).
  String? get right {
    final q = question;
    if (q == null) return null;
    if (q.correctOptions case final keys? when keys.isNotEmpty) {
      return keys.map((i) => optionText(q, i)).join('، أو ');
    }
    if (q.acceptedAnswers case final keys? when keys.isNotEmpty) {
      return keys.first;
    }
    return null;
  }
}

/// The words of option [i] (its original place), or its letter when they are inside the picture or not on this device.
String optionText(ExamFileQuestion? q, int i) {
  final options = q?.options ?? q?.optionsAr;
  if (options != null && i >= 0 && i < options.length) {
    final text = options[i].trim();
    if (text.isNotEmpty) return text;
  }
  return i >= 0 && i < kOptionLetters.length
      ? 'الاختيار ${kOptionLetters[i]}'
      : 'الاختيار ${i + 1}';
}

/// The answers of [r] as the student's paper had them: every question of their own set in its order, the blank ones
/// too. [questions] is the exam's whole question file; without it (or without [exam]) only what was answered is known,
/// so it is listed in the exam's order as far as [known] says. A mark typed for the whole paper has no answers.
List<SheetAnswer> sheetAnswers(
  ExamResultRow r, {
  ExamRow? exam,
  ExamQuestionFile? questions,
  Map<String, ExamFileQuestion> known = const {},
}) {
  if (r.answers.isEmpty) return const [];
  final byId = {for (final a in r.answers) a.questionId: a};
  if (exam != null && questions != null) {
    final set = studentQuestionSet(
      settings: exam.settings,
      questions: questions.toFrozen(),
      studentId: r.paperModel == null
          ? r.studentId
          : paperModelSeed(exam.id, r.paperModel!),
      attempt: r.attempt ?? 0,
    );
    final file = {for (final q in questions.questions) q.id: q};
    return [
      for (final (i, id) in [...set.questionIds, ...set.bonusIds].indexed)
        SheetAnswer(number: i + 1, question: file[id], answer: byId[id]),
    ];
  }
  final list = [
    for (final (i, a) in r.answers.indexed)
      SheetAnswer(
        number: known[a.questionId]?.position ?? i + 1,
        question: known[a.questionId],
        answer: a,
      ),
  ];
  return list..sort((a, b) => a.number.compareTo(b.number));
}
