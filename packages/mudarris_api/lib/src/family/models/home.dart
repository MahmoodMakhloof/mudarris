import '../../classes/classes_on.dart';
import '../../core/money.dart';
import '../../feed/feed_json.dart' show money;
import 'attendance_month.dart';
import 'classes_month.dart';
import 'exams.dart';
import 'family_json.dart';
import 'homework_month.dart';
import 'money.dart';
import 'student.dart';
import 'teacher.dart';

enum FamilySubscriptionState implements WireEnum {
  overdue('overdue'),
  due('due'),
  paid('paid'),
  none('none'),
  unknown('');

  const FamilySubscriptionState(this.wire);
  @override
  final String wire;
}

class AttendanceSummary {
  AttendanceSummary.fromJson(Map<String, dynamic> j)
    : counts = decodeCounts(
        FamilyAttendanceStatus.values,
        FamilyAttendanceStatus.unknown,
        j['counts'],
      ),
      lastDays = mapList(j['lastDays'], AttendanceDay.fromJson);
  final Map<FamilyAttendanceStatus, int> counts;
  final List<AttendanceDay> lastDays;
}

class HomeworkSummary {
  HomeworkSummary.fromJson(Map<String, dynamic> j)
    : counts = decodeCounts(
        FamilyHomeworkStatus.values,
        FamilyHomeworkStatus.unknown,
        j['counts'],
      ),
      lastDays = mapList(j['lastDays'], HomeworkDay.fromJson);
  final Map<FamilyHomeworkStatus, int> counts;
  final List<HomeworkDay> lastDays;
}

class _HomeBase {
  _HomeBase(Map<String, dynamic> j)
    : today = j['today'] as String,
      month = j['month'] as String,
      teacher = TeacherBrand.fromJson(jsonMap(j['teacher'])),
      student = FamilyStudent.fromJson(jsonMap(j['student'])),
      attendance = AttendanceSummary.fromJson(jsonMap(j['attendance'])),
      homework = HomeworkSummary.fromJson(jsonMap(j['homework'])),
      latestExam = j['latestExam'] == null
          ? null
          : ExamSummary.fromJson(jsonMap(j['latestExam'])),
      classChanges = mapList(j['classChanges'], ClassChange.fromJson),
      lastClass = j['lastClass'] == null
          ? null
          : ClassNote.fromJson(jsonMap(j['lastClass']));
  final String today;
  final String month;
  final TeacherBrand teacher;
  final FamilyStudent student;
  final AttendanceSummary attendance;
  final HomeworkSummary homework;
  final ExamSummary? latestExam;

  /// The classes of the group that are not as the timetable says, from today on.
  final List<ClassChange> classChanges;

  /// The last class with something written: what was taught, the homework.
  final ClassNote? lastClass;
}

class HomeMoney {
  HomeMoney.fromJson(Map<String, dynamic> j)
    : currentInvoice = j['currentInvoice'] == null
          ? null
          : FamilyInvoice.fromJson(jsonMap(j['currentInvoice'])),
      outstandingTotal = money(j['outstandingTotal']),
      creditBalance = money(j['creditBalance']),
      classesLeft = (j['classesLeft'] as num?)?.toInt(),
      lastPayment = j['lastPayment'] == null
          ? null
          : FamilyPayment.fromJson(jsonMap(j['lastPayment']));
  final FamilyInvoice? currentInvoice;
  final Money outstandingTotal;
  final Money creditBalance;

  /// How many classes the credit covers, for who pays by the class; null for everybody else.
  final int? classesLeft;
  final FamilyPayment? lastPayment;
}

/// `GET /family/home` for a parent key. Throws [FormatException] for any other scope.
class ParentHome extends _HomeBase {
  ParentHome.fromJson(super.j) : money = _parentMoney(j);

  static HomeMoney _parentMoney(Map<String, dynamic> j) {
    requireScope(j, 'parent');
    return HomeMoney.fromJson(jsonMap(j['money']));
  }

  final HomeMoney money;
}

/// The student home subscription reminder: a state and a month, never an amount.
class Subscription {
  Subscription.fromJson(Map<String, dynamic> j)
    : state = decodeEnum(
        FamilySubscriptionState.values,
        j['state'],
        FamilySubscriptionState.unknown,
      ),
      month = j['month'] as String?;
  final FamilySubscriptionState state;
  final String? month;
}

/// `GET /family/home` for a student key. Carries no money type at all; throws
/// [FormatException] for any other scope.
class StudentHome extends _HomeBase {
  StudentHome.fromJson(super.j) : subscription = _sub(j);

  static Subscription _sub(Map<String, dynamic> j) {
    requireScope(j, 'student');
    return Subscription.fromJson(jsonMap(j['subscription']));
  }

  final Subscription subscription;
}
