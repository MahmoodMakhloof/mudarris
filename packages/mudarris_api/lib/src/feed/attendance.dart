import 'feed_enums.dart';
import 'feed_json.dart';

/// A `attendance` feed row (`view_attendance`). Its id is the natural key `sessionId(attendance, student, group, date)`.
class AttendanceRow extends FeedRow {
  AttendanceRow.fromJson(this.raw)
    : id = raw['id'] as String,
      studentId = raw['studentId'] as String,
      groupId = raw['groupId'] as String,
      date = raw['date'] as String,
      status = AttendanceStatus.decode(raw['status']),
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
  final AttendanceStatus status;
  final String? notes;
  final String? markedBy;

  @override
  Map<String, Enum?> get enumFields => {'status': status};
}
