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
      percent = j['percent'] as num?;
  final String examId;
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
      kind = decodeEnum(
        FamilyAnswerKind.values,
        j['kind'],
        FamilyAnswerKind.unknown,
      ),
      correct = j['correct'] as bool?,
      marks = _marks(j['marks']),
      maxMarks = _marks(j['maxMarks']);
  final String questionId;
  final FamilyAnswerKind kind;
  final bool? correct;
  final Marks? marks;
  final Marks? maxMarks;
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
