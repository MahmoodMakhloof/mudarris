import '../core/marks.dart';
import 'feed_enums.dart';
import 'feed_json.dart';

/// One answer in an `exam_results` row: the answer as sent plus the server's grading.
/// For a non-essay answer, [isCorrect], [awardedMarks] and [numericMarkedCorrect] are
/// null until the exam is `finished`.
class ResultAnswer {
  ResultAnswer.fromJson(this.raw)
    : questionId = raw['questionId'] as String,
      selectedOption = raw['selectedOption'] as int?,
      numericAnswer = raw['numericAnswer'] as String?,
      numericMarkedCorrect = raw['numericMarkedCorrect'] as bool?,
      textAnswer = raw['textAnswer'] as String?,
      photoIds = stringList(raw['photoIds']),
      answeredAt = raw['answeredAt'] as String?,
      isCorrect = raw['isCorrect'] as bool?,
      awardedMarks = marksOrNull(raw['awardedMarks']),
      feedback = raw['feedback'] as String?,
      gradedBy = raw['gradedBy'] as String?,
      gradedAt = raw['gradedAt'] as String?;

  final Map<String, dynamic> raw;
  final String questionId;
  final int? selectedOption;
  final String? numericAnswer;
  final bool? numericMarkedCorrect;
  final String? textAnswer;
  final List<String> photoIds;
  final String? answeredAt;
  final bool? isCorrect;
  final Marks? awardedMarks;
  final String? feedback;
  final String? gradedBy;
  final String? gradedAt;
}

/// A `tabSwitches` entry.
class TabSwitch {
  const TabSwitch({required this.ts, required this.event});

  factory TabSwitch.fromJson(Map<String, dynamic> json) =>
      TabSwitch(ts: json['ts'] as String, event: json['event'] as String);

  final String ts;

  /// `hidden` or `visible`.
  final String event;
}

/// An `exam_results` feed row (`view_results`): a server-derived cache, never written by devices.
class ExamResultRow extends FeedRow {
  ExamResultRow.fromJson(this.raw)
    : id = raw['id'] as String,
      examId = raw['examId'] as String,
      studentId = raw['studentId'] as String,
      source = ResultSource.decode(raw['source']),
      attempt = raw['attempt'] as int?,
      revision = raw['revision'] as int?,
      status = ResultStatus.decode(raw['status']),
      answers = mapList(raw['answers'], ResultAnswer.fromJson),
      unknownAnswerIds = stringList(raw['unknownAnswerIds']),
      startedAt = raw['startedAt'] as String?,
      submittedAt = raw['submittedAt'] as String?,
      timeTakenSeconds = raw['timeTakenSeconds'] as int?,
      blockedReason = raw['blockedReason'] as String?,
      tabSwitches = mapList(raw['tabSwitches'], TabSwitch.fromJson),
      tabSwitchCount = raw['tabSwitchCount'] as int,
      paperModel = raw['paperModel'] as int?,
      offRoster = raw['offRoster'] as bool,
      totalMarks = marks(raw['totalMarks']),
      autoScore = marks(raw['autoScore']),
      essayScore = marks(raw['essayScore']),
      score = marks(raw['score']),
      bonusEarned = marks(raw['bonusEarned']),
      manualBonus = marks(raw['manualBonus']),
      bonus = marks(raw['bonus']),
      effectiveScore = marks(raw['effectiveScore']),
      percentage = marks(raw['percentage']),
      rank = raw['rank'] as int?,
      essayState = EssayState.decode(raw['essayState']),
      essaysTotal = raw['essaysTotal'] as int,
      essaysGraded = raw['essaysGraded'] as int,
      approvedBy = raw['approvedBy'] as String?,
      approvedAt = raw['approvedAt'] as String?,
      familyVisible = raw['familyVisible'] as bool,
      familyVisibleAt = raw['familyVisibleAt'] as String?,
      updatedAt = raw['updatedAt'] as String;

  @override
  final Map<String, dynamic> raw;

  /// `examResultId(examId, studentId)`.
  @override
  final String id;
  final String examId;
  final String studentId;
  final ResultSource? source;
  final int? attempt;
  final int? revision;

  /// Null when nothing counts yet (e.g. only ignored draft try-outs).
  final ResultStatus? status;

  /// In `questionId` order.
  final List<ResultAnswer> answers;
  final List<String> unknownAnswerIds;
  final String? startedAt;
  final String? submittedAt;
  final int? timeTakenSeconds;
  final String? blockedReason;
  final List<TabSwitch> tabSwitches;
  final int tabSwitchCount;

  /// The printed model a paper was entered for, from 1 (`أ`); null for an
  /// online result and for a paper in the student's own order.
  final int? paperModel;
  final bool offRoster;
  final Marks totalMarks;
  final Marks autoScore;
  final Marks essayScore;
  final Marks score;
  final Marks bonusEarned;
  final Marks manualBonus;
  final Marks bonus;
  final Marks effectiveScore;

  /// `0.00`..`100.00` in hundredths of a percent.
  final Marks percentage;
  final int? rank;
  final EssayState essayState;
  final int essaysTotal;
  final int essaysGraded;
  final String? approvedBy;
  final String? approvedAt;
  final bool familyVisible;
  final String? familyVisibleAt;
  final String updatedAt;

  @override
  Map<String, Enum?> get enumFields => {
    'source': source,
    'status': status,
    'essayState': essayState,
  };
}
