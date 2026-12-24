import 'dart:async';
import 'dart:typed_data';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/question_bank_repository.dart';

const fakeLessonA = '00000000-0000-4000-8000-0000000000a1';
const fakeLessonB = '00000000-0000-4000-8000-0000000000a2';
const fakeQuestionId = '00000000-0000-4000-8000-0000000000b1';
const fakeImageId = '00000000-0000-4000-8000-0000000000c1';

Map<String, dynamic> lessonJson(
  String id, {
  String name = 'الفصل الأول',
  String subject = 'math',
  String? grade = '3rd_secondary',
  String? term = 'term1',
}) => {
  'id': id,
  'subject': subject,
  'stage': 'secondary',
  'gradeYear': grade,
  'term': term,
  'name': name,
  'sortOrder': 0,
};

Map<String, dynamic> questionJson(
  String id, {
  String? lessonId,
  String type = 'mcq',
  String? text = 'ما ناتج 2+2؟',
  String difficulty = 'easy',
  String? imageId,
}) => {
  'id': id,
  'subject': 'math',
  'stage': 'secondary',
  'gradeYear': '3rd_secondary',
  'term': 'term1',
  'lessonId': lessonId,
  'type': type,
  'text': text,
  'textAr': null,
  'imageId': imageId,
  'optionCount': type == 'mcq' ? 4 : null,
  'options': type == 'mcq' ? ['1', '2', '3', '4'] : null,
  'optionsAr': null,
  'optionsInImage': false,
  'correctOptions': type == 'mcq' ? [3] : null,
  'acceptedAnswers': type == 'numeric' ? ['4'] : null,
  'explanation': null,
  'explanationImageId': null,
  'difficulty': difficulty,
  'tags': <String>[],
  'defaultMarks': '1.00',
  'timesUsed': 0,
  'deletedAt': null,
  'updatedAt': '2026-12-01T10:00:00.000Z',
};

LessonEntry lessonEntry(
  String id, {
  String name = 'الفصل الأول',
  bool pending = false,
}) => LessonEntry(
  LessonRow.fromJson(lessonJson(id, name: name)),
  pending: pending,
);

QuestionEntry questionEntry(
  String id, {
  String? lessonId,
  String type = 'mcq',
  String? text = 'ما ناتج 2+2؟',
  bool pending = false,
}) => QuestionEntry(
  QuestionRow.fromJson(
    questionJson(id, lessonId: lessonId, type: type, text: text),
  ),
  pending: pending,
);

/// A [QuestionBankAccess] that records every call; no database.
class FakeQuestionBankAccess implements QuestionBankAccess {
  FakeQuestionBankAccess({this.lessons = const [], this.questions = const []});

  List<LessonEntry> lessons;
  List<QuestionEntry> questions;
  final _changes = StreamController<void>.broadcast(sync: true);

  /// A question that was written meanwhile.
  void put(QuestionEntry e) {
    questions = [...questions, e];
    _changes.add(null);
  }

  final createdLessons = <LessonDraft>[];
  final lessonPatches = <(String, Map<String, dynamic>)>[];
  final deletedLessons = <String>[];
  final createdQuestions = <QuestionDraft>[];
  final questionPatches = <(String, Map<String, dynamic>)>[];
  final deletedQuestions = <String>[];
  final uploads = <(Uint8List, String)>[];
  Object? saveError;
  Object? uploadError;

  @override
  Stream<List<LessonEntry>> watchLessons() async* {
    yield lessons;
    await for (final _ in _changes.stream) {
      yield lessons;
    }
  }

  @override
  Stream<List<QuestionEntry>> watchQuestions({String? lessonId}) async* {
    List<QuestionEntry> current() => [
      for (final q in questions)
        if (lessonId == null || q.question.lessonId == lessonId) q,
    ];
    yield current();
    await for (final _ in _changes.stream) {
      yield current();
    }
  }

  @override
  Future<String> createLesson(LessonDraft draft) async {
    if (saveError != null) throw saveError!;
    createdLessons.add(draft);
    return fakeLessonB;
  }

  @override
  Future<void> patchLesson(String id, Map<String, dynamic> fields) async {
    if (saveError != null) throw saveError!;
    lessonPatches.add((id, fields));
  }

  @override
  Future<void> deleteLesson(String id) async {
    deletedLessons.add(id);
    lessons = [
      for (final l in lessons)
        if (l.lesson.id != id) l,
    ];
    _changes.add(null);
  }

  @override
  Future<String> createQuestion(QuestionDraft draft) async {
    if (saveError != null) throw saveError!;
    createdQuestions.add(draft);
    return fakeQuestionId;
  }

  @override
  Future<void> patchQuestion(String id, Map<String, dynamic> fields) async {
    if (saveError != null) throw saveError!;
    questionPatches.add((id, fields));
  }

  @override
  Future<void> deleteQuestion(String id) async {
    deletedQuestions.add(id);
    questions = [
      for (final q in questions)
        if (q.question.id != id) q,
    ];
    _changes.add(null);
  }

  @override
  Future<String> uploadImage(Uint8List bytes, String contentType) async {
    if (uploadError != null) throw uploadError!;
    uploads.add((bytes, contentType));
    return fakeImageId;
  }
}
