import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';

import 'fake_results.dart';

ResultEntry resultEntry(
  String studentId, {
  bool pending = false,
  String source = 'online',
  String autoScore = '4.00',
  String essayScore = '0.00',
  String manualBonus = '0.00',
  int essaysTotal = 0,
  int essaysGraded = 0,
  String essayState = 'none',
  List<Map<String, dynamic>>? answers,
}) => ResultEntry(
  ExamResultRow.fromJson({
    ...resultJson(
      studentId,
      source: source,
      autoScore: autoScore,
      essayScore: essayScore,
      manualBonus: manualBonus,
      essaysTotal: essaysTotal,
      essaysGraded: essaysGraded,
      essayState: essayState,
      answers: answers ?? <Map<String, dynamic>>[],
    ),
    'effectiveScore': autoScore,
  }),
  pending: pending,
);

/// An [ExamResultsAccess] over an in-memory list; records every call. The real
/// repository (and its validation) is covered in `exam_results_repository_test`.
class FakeExamResultsAccess implements ExamResultsAccess {
  FakeExamResultsAccess([List<ResultEntry> initial = const []])
    : entries = [...initial];

  List<ResultEntry> entries;
  final _changes = StreamController<void>.broadcast(sync: true);
  final graded = <Map<String, Object?>>[];
  final bonuses = <(String, String, String)>[];
  final approvals = <(String, List<String>)>[];
  final papers = <Map<String, Object?>>[];
  final paperCopies = <String, PaperCopy>{};
  Object? gradeError;
  Object? bonusError;
  Object? paperError;
  Object? summaryError;
  int summaryCalls = 0;

  /// A result that arrives while a page is open.
  void put(ResultEntry e) {
    entries = [
      for (final x in entries)
        if (x.row.studentId != e.row.studentId || x.row.examId != e.row.examId)
          x,
      e,
    ];
    _changes.add(null);
  }

  Stream<T> _live<T>(T Function() read) async* {
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  @override
  Stream<List<ResultEntry>> watchForExam(String examId) => _live(
    () => [
      for (final e in entries)
        if (e.row.examId == examId) e,
    ],
  );

  @override
  Stream<ResultEntry?> watchOne(String examId, String studentId) => _live(() {
    for (final e in entries) {
      if (e.row.examId == examId && e.row.studentId == studentId) return e;
    }
    return null;
  });

  @override
  Stream<List<ResultEntry>> watchForStudent(String studentId) => _live(
    () => [
      for (final e in entries)
        if (e.row.studentId == studentId) e,
    ],
  );

  @override
  Future<ResultsSummary> summary(String examId) {
    summaryCalls++;
    if (summaryError != null) return Future.error(summaryError!);
    return Future.value(
      ResultsSummary.fromJson({
        'examId': examId,
        'participants': 2,
        'absent': 1,
        'inProgress': 0,
        'submitted': 1,
        'timedOut': 0,
        'blocked': 0,
        'pendingEssays': 0,
        'average': '80.00',
        'highest': '90.00',
        'lowest': '70.00',
        'ranking': <Object>[],
      }),
    );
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
    if (gradeError != null) throw gradeError!;
    graded.add({
      'studentId': studentId,
      'questionId': questionId,
      'marksText': marksText,
      'max': questionMarks.toWire(),
      'feedback': feedback,
    });
  }

  @override
  Future<void> setBonus(
    String examId,
    String studentId,
    String bonusText,
  ) async {
    if (bonusError != null) throw bonusError!;
    bonuses.add((examId, studentId, bonusText));
  }

  @override
  Future<void> approve(String examId, List<String> studentIds) async {
    approvals.add((examId, studentIds));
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
    if (paperError != null) throw paperError!;
    papers.add({
      'studentId': studentId,
      'answers': [for (final a in answers) a.toJson()],
      'override': overrideScoreText,
      'total': totalMarks.toWire(),
      'essays': setHasEssays,
      'model': ?model,
    });
  }

  @override
  Future<PaperCopy?> paperCopy(String examId, String studentId) async =>
      paperCopies['$examId:$studentId'];
}
