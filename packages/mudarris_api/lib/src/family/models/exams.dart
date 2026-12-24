import '../../core/marks.dart';
import 'family_json.dart';

enum FamilyExamResultStatus implements WireEnum {
  graded('graded'),
  essayPending('essay_pending'),
  absent('absent'),
  unknown('');

  const FamilyExamResultStatus(this.wire);
  @override
  final String wire;
}

enum FamilyAnswerKind implements WireEnum {
  mcq('mcq'),
  numeric('numeric'),
  essay('essay'),
  unknown('');

  const FamilyAnswerKind(this.wire);
  @override
  final String wire;
}

Marks? _marks(Object? v) => v == null ? null : Marks.parse(v as String);

/// One released exam result (list item, home `latestExam`, and the head of a detail).
class ExamSummary {
  ExamSummary.fromJson(Map<String, dynamic> j)
    : examId = j['examId'] as String,
      title = j['title'] as String,
      subject = j['subject'] as String?,
      examDate = j['examDate'] as String?,
      status = decodeEnum(
        FamilyExamResultStatus.values,
        j['status'],
        FamilyExamResultStatus.unknown,
      ),
      statusRaw = j['status'] as String? ?? '',
      score = _marks(j['score']),
      totalMarks = _marks(j['totalMarks']),
      percent = j['percent'] as num?,
      submittedAt = j['submittedAt'] as String?;
  final String examId;
  final String title;
  final String? subject;
  final String? examDate;
  final FamilyExamResultStatus status;
  final String statusRaw;
  final Marks? score;
  final Marks? totalMarks;
  final num? percent;

  /// The UTC `Z` string exactly as received: it is the `before` cursor of the next page.
  final String? submittedAt;
}

class TrendPoint {
  TrendPoint.fromJson(Map<String, dynamic> j)
    : examId = j['examId'] as String,
      title = j['title'] as String? ?? '',
      date = j['date'] as String?,
      percent = j['percent'] as num?;
  final String examId;
  final String title;

  /// The exam's own date (`YYYY-MM-DD`).
  final String? date;
  final num? percent;
}

/// `GET /family/exams`.
class ExamList {
  ExamList.fromJson(Map<String, dynamic> j)
    : items = mapList(j['items'], ExamSummary.fromJson),
      trend = mapList(j['trend'], TrendPoint.fromJson);
  final List<ExamSummary> items;

  /// The last 10 graded percents, oldest first.
  final List<TrendPoint> trend;
}

class ExamAnswer {
  ExamAnswer.fromJson(Map<String, dynamic> j)
    : questionId = j['questionId'] as String,
      number = (j['number'] as num?)?.toInt(),
      kind = decodeEnum(
        FamilyAnswerKind.values,
        j['kind'],
        FamilyAnswerKind.unknown,
      ),
      answered = j['answered'] as bool? ?? true,
      correct = j['correct'] as bool?,
      marks = _marks(j['marks']),
      maxMarks = _marks(j['maxMarks']),
      note = j['note'] as String?;
  final String questionId;

  /// The question's number on this student's own paper, from 1.
  final int? number;
  final FamilyAnswerKind kind;

  /// False for a question left blank.
  final bool answered;
  final bool? correct;
  final Marks? marks;
  final Marks? maxMarks;

  /// What the teacher wrote about an essay.
  final String? note;
}

/// `GET /family/exams/:examId`.
class ExamDetail {
  ExamDetail.fromJson(Map<String, dynamic> j)
    : summary = ExamSummary.fromJson(j),
      answers = mapList(j['answers'], ExamAnswer.fromJson),
      gradedPaperUrls = stringList(j['gradedPaperUrls']);
  final ExamSummary summary;
  final List<ExamAnswer> answers;

  /// Signed storage URLs of the answer photos; on a storage 403 refetch the detail.
  final List<String> gradedPaperUrls;
}
