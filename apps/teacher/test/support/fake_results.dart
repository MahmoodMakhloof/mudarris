import 'dart:convert';
import 'dart:typed_data';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

const resExamId = '00000000-0000-4000-8000-0000000000f1';
const resStudent1 = '00000000-0000-4000-8000-0000000000a1';
const resStudent2 = '00000000-0000-4000-8000-0000000000a2';
const resQ1 = '00000000-0000-4000-8000-0000000000c1';
const resQ2 = '00000000-0000-4000-8000-0000000000c2';
const resQ3 = '00000000-0000-4000-8000-0000000000c3';

Map<String, dynamic> resultJson(
  String studentId, {
  String source = 'online',
  String autoScore = '4.00',
  String essayScore = '0.00',
  String manualBonus = '0.00',
  String bonusEarned = '0.00',
  String total = '10.00',
  int essaysTotal = 2,
  int essaysGraded = 0,
  String essayState = 'pending',
  List<Map<String, dynamic>>? answers,
}) => {
  'id': examResultId(resExamId, studentId),
  'examId': resExamId,
  'studentId': studentId,
  'source': source,
  'attempt': 1,
  'revision': 3,
  'status': 'submitted',
  'answers':
      answers ??
      [
        {
          'questionId': resQ1,
          'textAnswer': 'إجابتي',
          'photoIds': <String>[],
          'awardedMarks': null,
          'feedback': null,
        },
        {
          'questionId': resQ2,
          'textAnswer': 'إجابة ثانية',
          'photoIds': <String>[],
          'awardedMarks': null,
          'feedback': null,
        },
      ],
  'unknownAnswerIds': <String>[],
  'startedAt': null,
  'submittedAt': null,
  'timeTakenSeconds': null,
  'blockedReason': null,
  'tabSwitches': <Object>[],
  'tabSwitchCount': 0,
  'offRoster': false,
  'totalMarks': total,
  'autoScore': autoScore,
  'essayScore': essayScore,
  'score': '4.00',
  'bonusEarned': bonusEarned,
  'manualBonus': manualBonus,
  'bonus': '0.00',
  'effectiveScore': '4.00',
  'percentage': '40.00',
  'rank': null,
  'essayState': essayState,
  'essaysTotal': essaysTotal,
  'essaysGraded': essaysGraded,
  'approvedBy': null,
  'approvedAt': null,
  'familyVisible': false,
  'familyVisibleAt': null,
  'updatedAt': '2026-12-01T10:00:00.000Z',
};

/// A frozen question as the file carries it.
Map<String, dynamic> fileQuestion(
  String id,
  int position, {
  String type = 'mcq',
  String marks = '2.00',
  bool cancelled = false,
  bool isBonus = false,
  String difficulty = 'easy',
  int options = 4,
}) => {
  'id': id,
  'position': position,
  'type': type,
  'isBonus': isBonus,
  'marks': marks,
  'difficulty': difficulty,
  'text': 'نص السؤال $position',
  'imageId': null,
  'optionCount': type == 'mcq' ? options : null,
  'options': type == 'mcq'
      ? [for (var i = 0; i < options; i++) 'خيار ${i + 1}']
      : null,
  'optionsInImage': false,
  'explanation': null,
  'explanationImageId': null,
  'cancelled': cancelled,
  if (type != 'essay') 'correctOptions': type == 'mcq' ? [1] : null,
  if (type != 'essay') 'acceptedAnswers': type == 'numeric' ? ['5'] : null,
};

/// A verified file model built the way the server builds it.
ExamQuestionFile buildFile(
  String set,
  List<Map<String, dynamic>> questions, {
  String examId = resExamId,
}) {
  final core = {'examId': examId, 'set': set, 'questions': questions};
  final hash = ExamQuestionFile.hashOf(core);
  return ExamQuestionFile.parse(canonicalJson({...core, 'hash': hash}));
}

/// An [ExamFilesAccess] over prebuilt files; records calls.
class FakeExamFilesAccess implements ExamFilesAccess {
  FakeExamFilesAccess({this.questionsFile, this.essaysFile});

  ExamQuestionFile? questionsFile;
  ExamQuestionFile? essaysFile;
  Object? questionsError;
  Object? essaysError;
  bool localMissing = false;
  final calls = <String>[];
  final photoCalls = <List<AnswerPhotoRef>>[];

  @override
  Future<ExamQuestionFile> questions(String examId) async {
    calls.add('questions');
    if (questionsError != null) throw questionsError!;
    return questionsFile ??
        (throw ExamFileMissing(examId, ExamFileSet.questions));
  }

  @override
  Future<ExamQuestionFile> essays(String examId) async {
    calls.add('essays');
    if (essaysError != null) throw essaysError!;
    return essaysFile ?? (throw ExamFileMissing(examId, ExamFileSet.essays));
  }

  @override
  Future<ExamQuestionFile> readLocal(String examId, ExamFileSet set) async {
    calls.add('local:${set.wire}');
    final f = set == ExamFileSet.questions ? questionsFile : essaysFile;
    if (localMissing || f == null) throw ExamFileMissing(examId, set);
    return f;
  }

  @override
  Future<Map<String, Uint8List>> images(
    String examId,
    ExamFileSet set,
    Iterable<String> imageIds,
  ) async => {};

  @override
  Future<Map<String, String>> answerPhotoUrls(
    String examId,
    List<AnswerPhotoRef> photos,
  ) async {
    photoCalls.add(photos);
    return {
      for (final p in photos) p.photoId: 'https://files.test/${p.photoId}',
    };
  }
}

/// Inserts a feed `exam_results` row.
Future<void> seedResult(
  Database db,
  Map<String, dynamic> data, {
  bool pending = false,
}) async {
  final spec = feedTableFor('exam_results')!;
  await db.insert(
    spec.table,
    spec.toRow(
      data['id'] as String,
      data,
      pending: pending,
      pendingCommandId: pending ? 'old-command' : null,
    ),
  );
}

/// A JSON round trip like the feed delivers (guards against non-JSON values).
Map<String, dynamic> roundTrip(Map<String, dynamic> m) =>
    (jsonDecode(jsonEncode(m)) as Map).cast<String, dynamic>();
