import '../core/marks.dart';
import '../exams/question_set.dart';
import 'feed_enums.dart';
import 'feed_json.dart';

/// An `exams[].essayGraders` entry: a staff grader and the essay questions assigned to them.
class EssayGrader {
  const EssayGrader({required this.staffId, required this.questionIds});

  factory EssayGrader.fromJson(Map<String, dynamic> json) => EssayGrader(
    staffId: json['staffId'] as String,
    questionIds: stringList(json['questionIds']),
  );

  final String staffId;
  final List<String> questionIds;
}

/// An `exams` feed row (`view_exams`). Never question content or answer keys: those come
/// from the content-addressed question files (`questionsHash` / `essaysHash`).
class ExamRow extends FeedRow {
  ExamRow.fromJson(this.raw)
    : id = raw['id'] as String,
      groupId = raw['groupId'] as String,
      kind = ExamKind.decode(raw['kind']),
      title = raw['title'] as String,
      subject = raw['subject'] as String,
      term = Term.decode(raw['term']),
      examDate = raw['examDate'] as String,
      durationMinutes = raw['durationMinutes'] as int,
      shuffleQuestions = raw['shuffleQuestions'] as bool,
      shuffleOptions = raw['shuffleOptions'] as bool,
      allowBack = raw['allowBack'] as bool,
      questionsPerStudent = raw['questionsPerStudent'] as int?,
      essaysPerStudent = raw['essaysPerStudent'] as int?,
      participantStudentIds = stringList(raw['participantStudentIds']),
      smartStudents = mapList(raw['smartStudents'], SmartStudent.fromJson),
      bonusStudentIds = stringList(raw['bonusStudentIds']),
      showWrongAnswersStudentIds = stringList(
        raw['showWrongAnswersStudentIds'],
      ),
      essayGraders = mapList(raw['essayGraders'], EssayGrader.fromJson),
      status = ExamStatus.decode(raw['status']),
      questionsHash = raw['questionsHash'] as String?,
      essaysHash = raw['essaysHash'] as String?,
      questionCount = raw['questionCount'] as int,
      essayCount = raw['essayCount'] as int,
      bonusCount = raw['bonusCount'] as int,
      marksPool = marks(raw['marksPool']),
      // Missing from a server older than marks-only exams.
      paperTotal = raw['paperTotal'] == null ? null : marks(raw['paperTotal']),
      createdAt = raw['createdAt'] as String,
      updatedAt = raw['updatedAt'] as String;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String groupId;
  final ExamKind kind;
  final String title;
  final String subject;
  final Term? term;

  /// `YYYY-MM-DD`.
  final String examDate;
  final int durationMinutes;
  final bool shuffleQuestions;
  final bool shuffleOptions;
  final bool allowBack;
  final int? questionsPerStudent;
  final int? essaysPerStudent;
  final List<String> participantStudentIds;
  final List<SmartStudent> smartStudents;
  final List<String> bonusStudentIds;
  final List<String> showWrongAnswersStudentIds;
  final List<EssayGrader> essayGraders;
  final ExamStatus status;

  /// sha256 hex of the questions / essays file, or null when the set is empty.
  final String? questionsHash;
  final String? essaysHash;
  final int questionCount;
  final int essayCount;
  final int bonusCount;
  final Marks marksPool;

  /// What a paper exam without questions is marked out of; null for every other exam.
  final Marks? paperTotal;

  /// The teacher corrected the papers by hand: there are no questions here, only each student's mark out of [paperTotal].
  bool get marksOnly => questionCount == 0 && paperTotal != null;
  final String createdAt;
  final String updatedAt;

  /// The inputs of `studentQuestionSet` for this exam.
  ExamSettings get settings => ExamSettings(
    examId: id,
    shuffleQuestions: shuffleQuestions,
    shuffleOptions: shuffleOptions,
    questionsPerStudent: questionsPerStudent,
    essaysPerStudent: essaysPerStudent,
    smartStudents: smartStudents,
    bonusStudentIds: bonusStudentIds,
  );

  @override
  Map<String, Enum?> get enumFields => {
    'kind': kind,
    'term': term,
    'status': status,
  };
}
