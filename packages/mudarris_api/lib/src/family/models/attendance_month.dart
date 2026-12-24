import 'family_json.dart';

enum FamilyAttendanceStatus implements WireEnum {
  present('present'),
  absent('absent'),
  late('late'),
  unknown('');

  const FamilyAttendanceStatus(this.wire);
  @override
  final String wire;
}

class AttendanceDay {
  AttendanceDay.fromJson(Map<String, dynamic> j)
    : date = j['date'] as String,
      groupId = j['groupId'] as String?,
      status = decodeEnum(
        FamilyAttendanceStatus.values,
        j['status'],
        FamilyAttendanceStatus.unknown,
      ),
      statusRaw = j['status'] as String? ?? '',
      notes = j['notes'] as String?,
      topic = j['topic'] as String?,
      homework = j['homework'] as String?;
  final String date;
  final String? groupId;
  final FamilyAttendanceStatus status;
  final String statusRaw;

  /// Parent scope only; absent for a student.
  final String? notes;

  /// What was taught that day, and what was asked for the next class.
  final String? topic;
  final String? homework;
}

/// `GET /family/attendance`.
class AttendanceMonth {
  AttendanceMonth.fromJson(Map<String, dynamic> j)
    : month = j['month'] as String,
      today = j['today'] as String,
      counts = decodeCounts(
        FamilyAttendanceStatus.values,
        FamilyAttendanceStatus.unknown,
        j['counts'],
      ),
      days = mapList(j['days'], AttendanceDay.fromJson);
  final String month;
  final String today;
  final Map<FamilyAttendanceStatus, int> counts;
  final List<AttendanceDay> days;
}
