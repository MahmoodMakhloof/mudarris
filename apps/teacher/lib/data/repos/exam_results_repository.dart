import 'dart:async';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/outbox.dart';
import 'exam_files_repository.dart' show ExamFilesRemote;
import 'marks_input.dart';

export 'exam_results_specs.dart' show examResultSpecs, recomputeTotals;

/// `local_prefs` key prefix of the sheet a teacher typed for (exam, student): the
/// feed hides per-answer correctness until the exam is finished (R13), so the paper
/// screen keeps its own copy.
const kPaperCopyPrefix = 'paper_copy:';

/// A refused input, named like the server rejection it would otherwise cause.
class ExamResultInputError implements Exception {
  const ExamResultInputError(this.code, [String? messageAr])
    : _messageAr = messageAr;

  /// `validation_failed`, `marks_exceed_question`, `marks_exceed_exam`,
  /// `typed_score_with_essays` or `negative_bonus`.
  final String code;
  final String? _messageAr;

  String get messageAr =>
      _messageAr ??
      (code == 'negative_bonus'
          ? 'الدرجة الإضافية ماينفعش تكون بالسالب.'
          : errorMessageAr(code));

  @override
  String toString() => 'ExamResultInputError($code)';
}

/// An `exam_results` row with whether its latest write is still unconfirmed.
class ResultEntry {
  const ResultEntry(this.row, {required this.pending});

  final ExamResultRow row;
  final bool pending;
}

/// What a teacher marked on a paper sheet for one question.
class PaperAnswer {
  const PaperAnswer(
    this.questionId, {
    this.selectedOption,
    this.numericMarkedCorrect,
  });

  factory PaperAnswer.fromJson(Map<String, dynamic> j) => PaperAnswer(
    j['questionId']! as String,
    selectedOption: j['selectedOption'] as int?,
    numericMarkedCorrect: j['numericMarkedCorrect'] as bool?,
  );

  final String questionId;

  /// In the exam's original option order (the printed position mapped back).
  final int? selectedOption;
  final bool? numericMarkedCorrect;

  bool get isBlank => selectedOption == null && numericMarkedCorrect == null;

  Map<String, dynamic> toJson() => {
    'questionId': questionId,
    if (selectedOption != null) 'selectedOption': selectedOption,
    if (numericMarkedCorrect != null)
      'numericMarkedCorrect': numericMarkedCorrect,
  };
}

/// The local copy of a paper sheet.
class PaperCopy {
  const PaperCopy({required this.answers, this.overrideScore, this.model});

  final List<PaperAnswer> answers;
  final String? overrideScore;

  /// The printed model it was entered for, from 1.
  final int? model;
}

/// What the result screens need; widget tests fake it.
abstract interface class ExamResultsAccess {
  Stream<List<ResultEntry>> watchForExam(String examId);
  Stream<ResultEntry?> watchOne(String examId, String studentId);
  Stream<List<ResultEntry>> watchForStudent(String studentId);

  /// `GET /exams/:id/results/summary` (online only).
  Future<ResultsSummary> summary(String examId);

  /// [marksText] is what the teacher typed; [questionMarks] is the question's
  /// marks from the frozen file.
  Future<void> gradeEssay({
    required String examId,
    required String studentId,
    required String questionId,
    required String marksText,
    required Marks questionMarks,
    String? feedback,
  });

  Future<void> setBonus(String examId, String studentId, String bonusText);

  /// Distinct students, sent 200 per command.
  Future<void> approve(String examId, List<String> studentIds);

  /// [totalMarks] is the student's total (their set's non-bonus marks) and
  /// [setHasEssays] whether it holds an uncancelled essay. [model] is the
  /// printed model the student had, from 1; null for their own order.
  Future<void> recordPaper({
    required String examId,
    required String studentId,
    required List<PaperAnswer> answers,
    String? overrideScoreText,
    required Marks totalMarks,
    required bool setHasEssays,
    int? model,
  });

  Future<PaperCopy?> paperCopy(String examId, String studentId);
}

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

String _id(String v, String name) {
  if (!_uuid.hasMatch(v)) throw ArgumentError.value(v, name, 'not a uuid');
  return v;
}

/// Results: reads the `exam_results` feed table, writes through the outbox
/// (`essay.grade`, `exam_result.*`). Every payload is checked against the strict
/// server schema before it is enqueued.
class ExamResultsRepository implements ExamResultsAccess {
  ExamResultsRepository({
    required Database db,
    required Outbox outbox,
    ExamFilesRemote? remote,
    Stream<void>? changes,
  }) : _db = db,
       _outbox = outbox,
       _remote = remote,
       _external = changes;

  final Database _db;
  final Outbox _outbox;
  final ExamFilesRemote? _remote;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  Stream<T> _watch<T>(Future<T> Function() read) {
    late StreamController<T> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    Future<void> emit() async {
      try {
        final v = await read();
        if (!out.isClosed) out.add(v);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<T>(
      onListen: () {
        own = _ticks.stream.listen((_) => emit());
        ext = _external?.listen((_) => emit());
        emit();
      },
      onCancel: () async {
        await own?.cancel();
        await ext?.cancel();
      },
    );
    return out.stream;
  }

  ResultEntry _entry(Map<String, Object?> r) {
    final spec = feedTableFor('exam_results')!;
    return ResultEntry(
      ExamResultRow.fromJson({'id': r['id'], ...spec.decodeData(r)}),
      pending: r[kPendingColumn] == 1,
    );
  }

  Future<List<ResultEntry>> _where(String col, String value) async {
    final rows = await _db.query(
      'exam_results',
      where: '$col = ?',
      whereArgs: [value],
    );
    return [for (final r in rows) _entry(r)];
  }

  @override
  Stream<List<ResultEntry>> watchForExam(String examId) =>
      _watch(() => _where('exam_id', examId));

  @override
  Stream<ResultEntry?> watchOne(String examId, String studentId) =>
      _watch(() async {
        final rows = await _db.query(
          'exam_results',
          where: 'id = ?',
          whereArgs: [examResultId(examId, studentId)],
        );
        return rows.isEmpty ? null : _entry(rows.first);
      });

  @override
  Stream<List<ResultEntry>> watchForStudent(String studentId) =>
      _watch(() async {
        final list = await _where('student_id', studentId);
        list.sort((a, b) => b.row.updatedAt.compareTo(a.row.updatedAt));
        return list;
      });

  @override
  Future<ResultsSummary> summary(String examId) {
    final r = _remote;
    if (r == null) throw StateError('no network layer');
    return r.resultsSummary(_id(examId, 'examId'));
  }

  Marks _marks(String text) {
    final m = parseMarksInput(text);
    if (m == null) throw const ExamResultInputError('validation_failed');
    return m;
  }

  @override
  Future<void> gradeEssay({
    required String examId,
    required String studentId,
    required String questionId,
    required String marksText,
    required Marks questionMarks,
    String? feedback,
  }) async {
    final marks = _marks(marksText);
    if (marks.hundredths > questionMarks.hundredths) {
      throw const ExamResultInputError('marks_exceed_question');
    }
    final note = feedback?.trim();
    if (note != null && note.length > 1000) {
      throw const ExamResultInputError('validation_failed');
    }
    await _outbox.enqueue('essay.grade', {
      'examId': _id(examId, 'examId'),
      'studentId': _id(studentId, 'studentId'),
      'questionId': _id(questionId, 'questionId'),
      'marks': marks.toWire(),
      // The schema allows null; a blank note is "no note".
      if (note != null && note.isNotEmpty) 'feedback': note,
    });
    _ticks.add(null);
  }

  @override
  Future<void> setBonus(
    String examId,
    String studentId,
    String bonusText,
  ) async {
    if (normalizeDigits(bonusText).trim().startsWith('-')) {
      throw const ExamResultInputError('negative_bonus');
    }
    final bonus = _marks(bonusText);
    await _outbox.enqueue('exam_result.set_bonus', {
      'examId': _id(examId, 'examId'),
      'studentId': _id(studentId, 'studentId'),
      'bonus': bonus.toWire(),
    });
    _ticks.add(null);
  }

  @override
  Future<void> approve(String examId, List<String> studentIds) async {
    _id(examId, 'examId');
    final ids = <String>[];
    for (final s in studentIds) {
      final id = _id(s, 'studentIds');
      if (!ids.contains(id)) ids.add(id);
    }
    if (ids.isEmpty) {
      throw ArgumentError.value(studentIds, 'studentIds', 'at least one');
    }
    for (var i = 0; i < ids.length; i += 200) {
      await _outbox.enqueue('exam_result.approve', {
        'examId': examId,
        'studentIds': ids.sublist(
          i,
          i + 200 > ids.length ? ids.length : i + 200,
        ),
      });
    }
    _ticks.add(null);
  }

  @override
  Future<void> recordPaper({
    required String examId,
    required String studentId,
    required List<PaperAnswer> answers,
    String? overrideScoreText,
    required Marks totalMarks,
    required bool setHasEssays,
    int? model,
  }) async {
    final seen = <String>{};
    final sent = <Map<String, dynamic>>[];
    for (final a in answers) {
      _id(a.questionId, 'questionId');
      if (!seen.add(a.questionId)) {
        throw ArgumentError.value(
          a.questionId,
          'answers',
          'duplicate question',
        );
      }
      final o = a.selectedOption;
      if (o != null && (o < 0 || o > 5)) {
        throw ArgumentError.value(o, 'selectedOption', '0..5');
      }
      if (!a.isBlank) sent.add(a.toJson());
    }
    if (sent.length > 300) {
      throw ArgumentError.value(sent.length, 'answers', 'at most 300');
    }
    String? override;
    final typed = overrideScoreText?.trim();
    if (typed != null && typed.isNotEmpty) {
      final m = _marks(typed);
      if (setHasEssays) {
        throw const ExamResultInputError('typed_score_with_essays');
      }
      // R7: a typed score above the student's total is a typo.
      if (m.hundredths > totalMarks.hundredths) {
        throw const ExamResultInputError('marks_exceed_exam');
      }
      override = m.toWire();
    }
    await _outbox.enqueue('exam_result.record_paper', {
      'examId': _id(examId, 'examId'),
      'studentId': _id(studentId, 'studentId'),
      'answers': sent,
      'overrideScore': ?override,
      'model': ?model,
    });
    await _db.insert(LocalTables.localPrefs, {
      'key': '$kPaperCopyPrefix$examId:$studentId',
      'value': jsonEncode({
        'answers': sent,
        'overrideScore': override,
        'model': model,
      }),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _ticks.add(null);
  }

  @override
  Future<PaperCopy?> paperCopy(String examId, String studentId) async {
    final rows = await _db.query(
      LocalTables.localPrefs,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['$kPaperCopyPrefix$examId:$studentId'],
    );
    if (rows.isEmpty) return null;
    final j = jsonDecode(rows.first['value']! as String) as Map;
    return PaperCopy(
      answers: [
        for (final a in (j['answers'] as List).cast<Map<String, dynamic>>())
          PaperAnswer.fromJson(a),
      ],
      overrideScore: j['overrideScore'] as String?,
      model: j['model'] as int?,
    );
  }
}
