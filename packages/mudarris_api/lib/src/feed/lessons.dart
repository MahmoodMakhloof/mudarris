import 'feed_enums.dart';
import 'feed_json.dart';

/// A `lessons` feed row (`view_exams`).
class LessonRow extends FeedRow {
  LessonRow.fromJson(this.raw)
    : id = raw['id'] as String,
      subject = raw['subject'] as String,
      stage = Stage.decode(raw['stage']),
      gradeYear = raw['gradeYear'] as String?,
      term = Term.decode(raw['term']),
      name = raw['name'] as String,
      sortOrder = raw['sortOrder'] as int;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String subject;
  final Stage stage;
  final String? gradeYear;
  final Term? term;
  final String name;
  final int sortOrder;

  @override
  Map<String, Enum?> get enumFields => {'stage': stage, 'term': term};
}
