import 'feed_enums.dart';
import 'feed_json.dart';

/// A `homework` feed row (`view_homework`). Its id is the natural key `sessionId(homework, student, group, date)`.
class HomeworkRow extends FeedRow {
  HomeworkRow.fromJson(this.raw)
    : id = raw['id'] as String,
      studentId = raw['studentId'] as String,
      groupId = raw['groupId'] as String,
      date = raw['date'] as String,
      status = HomeworkStatus.decode(raw['status']),
      notes = raw['notes'] as String?,
      markedBy = raw['markedBy'] as String?;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String studentId;
  final String groupId;

  /// `YYYY-MM-DD` in the tenant time zone.
  final String date;
  final HomeworkStatus status;
  final String? notes;
  final String? markedBy;

  @override
  Map<String, Enum?> get enumFields => {'status': status};
}
