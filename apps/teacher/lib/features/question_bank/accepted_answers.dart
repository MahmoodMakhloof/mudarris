import '../../data/repos/question_bank_repository.dart';

/// The accepted answers of a numeric question, as the teacher typed them.
class AcceptedAnswers {
  const AcceptedAnswers(this.answers, this.invalid);

  /// Each answer, trimmed, as typed.
  final List<String> answers;

  /// The pieces that are not plain numbers or fractions.
  final List<String> invalid;

  bool get isValid => answers.isNotEmpty && invalid.isEmpty;
}

/// A comma that is not between two digits (Western, Arabic-Indic or Persian).
final _looseComma = RegExp(r'(?<![\d\u0660-\u0669\u06F0-\u06F9]),|,(?![\d\u0660-\u0669\u06F0-\u06F9])');

/// Splits [raw] into accepted answers.
///
/// Students' answers read a comma as a decimal point (`3,5` is 3.5), so a comma
/// between two digits stays part of the number. Answers are separated by new
/// lines, `;`, `؛`, the Arabic comma `،`, or a comma not between digits
/// (`7, 14/2`). The answers keep their digits as typed; the server normalises
/// them when it grades.
AcceptedAnswers parseAcceptedAnswers(String raw) {
  final answers = <String>[];
  final invalid = <String>[];
  for (final piece
      in raw.replaceAll(_looseComma, '\n').split(RegExp(r'[\n\r;؛،]'))) {
    final a = piece.trim();
    if (a.isEmpty) continue;
    answers.add(a);
    if (!isPlainNumber(a)) invalid.add(a);
  }
  return AcceptedAnswers(answers, invalid);
}
