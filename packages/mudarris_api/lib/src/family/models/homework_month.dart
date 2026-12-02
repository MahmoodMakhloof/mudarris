import 'family_json.dart';

enum FamilyHomeworkStatus implements WireEnum {
  done('done'),
  notDone('not_done'),
  late('late'),
  notSubmitted('not_submitted'),
  unknown('');

  const FamilyHomeworkStatus(this.wire);
  @override
  final String wire;
}

class HomeworkDay {
  HomeworkDay.fromJson(Map<String, dynamic> j)
    : date = j['date'] as String,
      groupId = j['groupId'] as String?,
      status = decodeEnum(
        FamilyHomeworkStatus.values,
        j['status'],
        FamilyHomeworkStatus.unknown,
      ),
      statusRaw = j['status'] as String? ?? '',
      notes = j['notes'] as String?;
  final String date;
  final String? groupId;
  final FamilyHomeworkStatus status;
  final String statusRaw;
  final String? notes;
}

/// `GET /family/homework`.
class HomeworkMonth {
  HomeworkMonth.fromJson(Map<String, dynamic> j)
    : month = j['month'] as String,
      today = j['today'] as String,
      counts = decodeCounts(
        FamilyHomeworkStatus.values,
        FamilyHomeworkStatus.unknown,
        j['counts'],
      ),
      days = mapList(j['days'], HomeworkDay.fromJson);
  final String month;
  final String today;
  final Map<FamilyHomeworkStatus, int> counts;
  final List<HomeworkDay> days;
}
