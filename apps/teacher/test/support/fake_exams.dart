import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';

const fakeExamId = '00000000-0000-4000-8000-0000000000f1';
const fakeExamId2 = '00000000-0000-4000-8000-0000000000f2';
const fakeGroupId = '00000000-0000-4000-8000-0000000000e1';

Map<String, dynamic> examJson(
  String id, {
  String status = 'draft',
  String kind = 'online',
  String title = 'امتحان الشهر',
  String groupId = fakeGroupId,
  int? qps,
  int questionCount = 0,
  int essayCount = 0,
  String? paperTotal,
  List<Map<String, dynamic>> graders = const [],
  List<String> participants = const [],
}) => {
  'id': id,
  'groupId': groupId,
  'kind': kind,
  'title': title,
  'subject': 'math',
  'term': 'term1',
  'examDate': '2026-12-10',
  'durationMinutes': 45,
  'shuffleQuestions': false,
  'shuffleOptions': false,
  'allowBack': true,
  'questionsPerStudent': qps,
  'essaysPerStudent': null,
  'participantStudentIds': participants,
  'smartStudents': <Map<String, dynamic>>[],
  'bonusStudentIds': <String>[],
  'showWrongAnswersStudentIds': <String>[],
  'essayGraders': graders,
  'status': status,
  'questionsHash': null,
  'essaysHash': null,
  'questionCount': questionCount,
  'essayCount': essayCount,
  'bonusCount': 0,
  'marksPool': '0.00',
  'paperTotal': paperTotal,
  'createdAt': '2026-12-01T10:00:00.000Z',
  'updatedAt': '2026-12-01T10:00:00.000Z',
};

ExamEntry examEntry(
  String id, {
  String status = 'draft',
  String kind = 'online',
  String title = 'امتحان الشهر',
  bool pending = false,
  int questionCount = 0,
  String groupId = fakeGroupId,
  String? paperTotal,
}) => ExamEntry(
  ExamRow.fromJson(
    examJson(
      id,
      status: status,
      kind: kind,
      title: title,
      questionCount: questionCount,
      groupId: groupId,
      paperTotal: paperTotal,
    ),
  ),
  pending: pending,
);

/// An [ExamsAccess] that records every call; no database.
class FakeExamsAccess implements ExamsAccess {
  FakeExamsAccess({List<ExamEntry>? exams, this.picks, this.regraded = false})
    : exams = exams ?? [];

  List<ExamEntry> exams;
  List<ExamQuestionPick>? picks;
  bool regraded;
  final _changes = StreamController<void>.broadcast(sync: true);
  final created = <ExamDraft>[];
  final patches = <(String, Map<String, dynamic>)>[];
  final setQuestionsCalls = <(String, List<ExamQuestionPick>)>[];
  final statuses = <(String, ExamStatus)>[];
  final deleted = <String>[];
  Object? saveError;

  Stream<T> _live<T>(T Function() read) async* {
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  @override
  Stream<List<ExamEntry>> watchAll() => _live(() => List.of(exams));

  @override
  Stream<ExamEntry?> watchOne(String id) => _live(() {
    for (final e in exams) {
      if (e.exam.id == id) return e;
    }
    return null;
  });

  @override
  Future<List<ExamQuestionPick>?> picksOf(String examId) async => picks;

  @override
  Future<bool> hasRegradeHistory(String examId) async => regraded;

  @override
  Future<String> create(ExamDraft draft) async {
    if (saveError != null) throw saveError!;
    created.add(draft);
    // As the outbox does: the new exam is there at once.
    exams = [
      ...exams,
      examEntry(
        fakeExamId2,
        kind: draft.kind,
        title: draft.title,
        groupId: draft.groupId,
        paperTotal: draft.paperTotal?.toWire(),
      ),
    ];
    return fakeExamId2;
  }

  @override
  Future<void> patch(String id, Map<String, dynamic> fields) async {
    if (saveError != null) throw saveError!;
    patches.add((id, fields));
  }

  @override
  Future<void> setQuestions(
    String examId,
    List<ExamQuestionPick> picks,
  ) async {
    if (saveError != null) throw saveError!;
    setQuestionsCalls.add((examId, picks));
  }

  @override
  Future<void> setStatus(String examId, ExamStatus status) async {
    if (saveError != null) throw saveError!;
    statuses.add((examId, status));
    exams = [
      for (final e in exams)
        if (e.exam.id == examId)
          ExamEntry(
            ExamRow.fromJson({...e.exam.raw, 'status': status.wire}),
            pending: true,
          )
        else
          e,
    ];
    _changes.add(null);
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    exams = [
      for (final e in exams)
        if (e.exam.id != id) e,
    ];
    _changes.add(null);
  }

  @override
  Future<void> regrade(
    String examId,
    String questionId,
    RegradeAction action, {
    List<int>? correctOptions,
    List<String>? acceptedAnswers,
  }) async {}
}
