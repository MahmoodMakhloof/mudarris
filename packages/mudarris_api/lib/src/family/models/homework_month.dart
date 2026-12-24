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
      notes = j['notes'] as String?,
      homework = j['homework'] as String?;
  final String date;
  final String? groupId;
  final FamilyHomeworkStatus status;
  final String statusRaw;
  final String? notes;

  /// The homework the mark is about, in the teacher's words.
  final String? homework;
}

/// What is asked for the next class.
class HomeworkDue {
  HomeworkDue.fromJson(Map<String, dynamic> j)
    : date = j['date'] as String,
      homework = j['homework'] as String;

  /// The class it was given in.
  final String date;
  final String homework;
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
      due = j['due'] == null ? null : HomeworkDue.fromJson(jsonMap(j['due'])),
      days = mapList(j['days'], HomeworkDay.fromJson);
  final String month;
  final String today;
  final Map<FamilyHomeworkStatus, int> counts;

  /// Null without one, once it is marked, and on any month but the current.
  final HomeworkDue? due;
  final List<HomeworkDay> days;
}
