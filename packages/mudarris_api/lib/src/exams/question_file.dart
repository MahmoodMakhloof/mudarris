import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/canonical_json.dart';
import '../core/marks.dart';
import '../feed/feed_enums.dart';
import '../feed/feed_json.dart';
import 'question_set.dart';

/// Which exam file: every question with its answer key, or the essays only (no key fields).
enum ExamFileSet implements WireEnum {
  questions('questions'),
  essays('essays'),
  unknown('');

  const ExamFileSet(this.wire);
  @override
  final String wire;
  static ExamFileSet decode(Object? v) => decodeEnum(values, v, unknown);
}

/// The file's content does not hash to the expected (or its own embedded) hash.
class ExamFileHashMismatch implements Exception {
  const ExamFileHashMismatch({required this.expected, required this.actual});

  final String expected;
  final String actual;

  @override
  String toString() =>
      'ExamFileHashMismatch(expected $expected, actual $actual)';
}

/// One frozen exam question as the question file carries it (docs/SYNC_PROTOCOL.md
/// "Exam question files").
class ExamFileQuestion {
  ExamFileQuestion.fromJson(this.raw)
    : id = raw['id'] as String,
      position = raw['position'] as int,
      type = QuestionType.decode(raw['type']),
      isBonus = raw['isBonus'] as bool,
      marks = Marks.parse(raw['marks'] as String),
      difficulty = Difficulty.decode(raw['difficulty']),
      text = raw['text'] as String?,
      textAr = raw['textAr'] as String?,
      imageId = raw['imageId'] as String?,
      optionCount = raw['optionCount'] as int?,
      options = stringListOrNull(raw['options']),
      optionsAr = stringListOrNull(raw['optionsAr']),
      optionsInImage = raw['optionsInImage'] as bool? ?? false,
      explanation = raw['explanation'] as String?,
      explanationImageId = raw['explanationImageId'] as String?,
      correctOptions = intListOrNull(raw['correctOptions']),
      acceptedAnswers = stringListOrNull(raw['acceptedAnswers']),
      cancelled = raw['cancelled'] as bool;

  final Map<String, dynamic> raw;

  /// `examQuestionId(examId, bankQuestionId)`.
  final String id;
  final int position;
  final QuestionType type;
  final bool isBonus;
  final Marks marks;
  final Difficulty? difficulty;
  final String? text;
  final String? textAr;
  final String? imageId;
  final int? optionCount;
  final List<String>? options;
  final List<String>? optionsAr;
  final bool optionsInImage;
  final String? explanation;
  final String? explanationImageId;

  /// Absent from the essays file.
  final List<int>? correctOptions;
  final List<String>? acceptedAnswers;
  final bool cancelled;

  /// The set-selection input, defaulted exactly as the API does
  /// (`difficulty ?? 'medium'`, `optionCount ?? 0`; exam-results.service.ts).
  FrozenQuestion toFrozen() => FrozenQuestion(
    id: id,
    position: position,
    type: raw['type'] as String,
    isBonus: isBonus,
    difficulty: (raw['difficulty'] as String?) ?? 'medium',
    optionsInImage: optionsInImage,
    optionCount: optionCount ?? 0,
  );
}

/// A content-addressed exam questions/essays file. `hash` = sha256 hex of the canonical
/// JSON of `{examId, set, questions}` (the file without `hash`), and equals the exam row's
/// `questionsHash` / `essaysHash`.
class ExamQuestionFile {
  ExamQuestionFile.fromJson(this.raw)
    : examId = raw['examId'] as String,
      set = ExamFileSet.decode(raw['set']),
      hash = raw['hash'] as String,
      questions = mapList(raw['questions'], ExamFileQuestion.fromJson),
      computedHash = hashOf(raw);

  /// Decodes [body] and verifies it: against [expectedHash] when given (the feed's hash),
  /// and always against its own embedded `hash`. Throws [ExamFileHashMismatch].
  factory ExamQuestionFile.parse(String body, {String? expectedHash}) {
    final f = ExamQuestionFile.fromJson(jsonMap(jsonDecode(body)));
    if (expectedHash != null && f.computedHash != expectedHash) {
      throw ExamFileHashMismatch(
        expected: expectedHash,
        actual: f.computedHash,
      );
    }
    if (!f.hashMatches) {
      throw ExamFileHashMismatch(expected: f.hash, actual: f.computedHash);
    }
    return f;
  }

  /// sha256 hex of `canonicalJson(file without "hash")`.
  static String hashOf(Map<String, dynamic> file) {
    final rest = Map<String, dynamic>.of(file)..remove('hash');
    return sha256.convert(utf8.encode(canonicalJson(rest))).toString();
  }

  final Map<String, dynamic> raw;
  final String examId;
  final ExamFileSet set;

  /// The hash embedded in the file.
  final String hash;

  /// The hash of the content as received.
  final String computedHash;

  /// In `position` order.
  final List<ExamFileQuestion> questions;

  bool get hashMatches => computedHash == hash;

  /// Question and explanation image ids the file references.
  Set<String> get imageIds => {
    for (final q in questions) ...[?q.imageId, ?q.explanationImageId],
  };

  /// The input of `studentQuestionSet`, in file order.
  List<FrozenQuestion> toFrozen() => [for (final q in questions) q.toFrozen()];
}
