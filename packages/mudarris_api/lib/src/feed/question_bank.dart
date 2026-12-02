import '../core/marks.dart';
import 'feed_enums.dart';
import 'feed_json.dart';

/// A `question_bank` feed row (`create_exams` only: it carries the answer key).
class QuestionRow extends FeedRow {
  QuestionRow.fromJson(this.raw)
    : id = raw['id'] as String,
      subject = raw['subject'] as String,
      stage = Stage.decode(raw['stage']),
      gradeYear = raw['gradeYear'] as String?,
      term = Term.decode(raw['term']),
      lessonId = raw['lessonId'] as String?,
      type = QuestionType.decode(raw['type']),
      text = raw['text'] as String?,
      textAr = raw['textAr'] as String?,
      imageId = raw['imageId'] as String?,
      optionCount = raw['optionCount'] as int?,
      options = stringListOrNull(raw['options']),
      optionsAr = stringListOrNull(raw['optionsAr']),
      optionsInImage = raw['optionsInImage'] as bool,
      correctOptions = intListOrNull(raw['correctOptions']),
      acceptedAnswers = stringListOrNull(raw['acceptedAnswers']),
      explanation = raw['explanation'] as String?,
      explanationImageId = raw['explanationImageId'] as String?,
      difficulty = Difficulty.decode(raw['difficulty']),
      tags = stringList(raw['tags']),
      defaultMarks = marks(raw['defaultMarks']),
      timesUsed = raw['timesUsed'] as int,
      deletedAt = raw['deletedAt'] as String?,
      updatedAt = raw['updatedAt'] as String;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String subject;
  final Stage stage;
  final String? gradeYear;
  final Term? term;
  final String? lessonId;
  final QuestionType type;
  final String? text;
  final String? textAr;
  final String? imageId;
  final int? optionCount;
  final List<String>? options;
  final List<String>? optionsAr;
  final bool optionsInImage;

  /// MCQ answer key (first = primary answer).
  final List<int>? correctOptions;

  /// Numeric answer key.
  final List<String>? acceptedAnswers;
  final String? explanation;
  final String? explanationImageId;
  final Difficulty? difficulty;
  final List<String> tags;
  final Marks defaultMarks;
  final int timesUsed;
  final String? deletedAt;
  final String updatedAt;

  bool get isDeleted => deletedAt != null;

  @override
  Map<String, Enum?> get enumFields => {
    'stage': stage,
    'term': term,
    'type': type,
    'difficulty': difficulty,
  };
}
