import 'family_json.dart';

enum FamilyStudentStatus implements WireEnum {
  active('active'),
  inactive('inactive'),
  suspended('suspended'),
  unknown('');

  const FamilyStudentStatus(this.wire);
  @override
  final String wire;
}

enum FamilyGroupStage implements WireEnum {
  primary('primary'),
  preparatory('preparatory'),
  secondary('secondary'),
  unknown('');

  const FamilyGroupStage(this.wire);
  @override
  final String wire;
}

enum FamilyWeekday implements WireEnum {
  saturday('saturday'),
  sunday('sunday'),
  monday('monday'),
  tuesday('tuesday'),
  wednesday('wednesday'),
  thursday('thursday'),
  friday('friday'),
  unknown('');

  const FamilyWeekday(this.wire);
  @override
  final String wire;
}

class ScheduleSlot {
  ScheduleSlot.fromJson(Map<String, dynamic> j)
    : day = decodeEnum(FamilyWeekday.values, j['day'], FamilyWeekday.unknown),
      time = j['time'] as String,
      durationMinutes = (j['durationMinutes'] as num).toInt(),
      location = j['location'] as String?;
  final FamilyWeekday day;

  /// 24h `HH:MM`.
  final String time;
  final int durationMinutes;
  final String? location;
}

class FamilyGroup {
  FamilyGroup.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String,
      subject = j['subject'] as String?,
      stage = decodeEnum(
        FamilyGroupStage.values,
        j['stage'],
        FamilyGroupStage.unknown,
      ),
      gradeYear = j['gradeYear'] as String?,
      isOnline = j['isOnline'] as bool? ?? false,
      schedule = mapList(j['schedule'], ScheduleSlot.fromJson);
  final String id;
  final String name;
  final String? subject;
  final FamilyGroupStage stage;

  /// Wire key such as `1st_secondary`; the client localizes it.
  final String? gradeYear;
  final bool isOnline;
  final List<ScheduleSlot> schedule;
}

/// `GET /family/student` and `home.student`.
class FamilyStudent {
  FamilyStudent.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = j['name'] as String,
      status = decodeEnum(
        FamilyStudentStatus.values,
        j['status'],
        FamilyStudentStatus.unknown,
      ),
      joinDate = j['joinDate'] as String?,
      group = j['group'] == null
          ? null
          : FamilyGroup.fromJson(jsonMap(j['group'])),
      privateSchedule = j['privateSchedule'] == null
          ? null
          : mapList(j['privateSchedule'], ScheduleSlot.fromJson);
  final String id;
  final String name;
  final FamilyStudentStatus status;
  final String? joinDate;
  final FamilyGroup? group;
  final List<ScheduleSlot>? privateSchedule;
}
