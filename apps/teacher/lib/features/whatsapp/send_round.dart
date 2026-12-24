import 'package:mudarris_api/mudarris_api.dart';

import '../../core/teacher_copy.dart';
import '../../core/tenant_clock.dart';
import '../../data/repos/access_codes_repository.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/classes_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/follow_up_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/homework_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/students_repository.dart';
import '../classes/class_words.dart' show lastBefore;
import '../exams/result_labels.dart';
import 'send_sheet.dart';
import 'template_vars.dart';
import 'templates_repository.dart';
import 'whatsapp_routes.dart';

/// One parent in a round, with the values their message is filled from.
class SendItem {
  const SendItem(this.student, this.values);

  final StudentRow student;
  final Map<String, String> values;
}

/// A round of messages: who gets one, and the text they start from.
class SendRound {
  const SendRound({required this.key, required this.kind, required this.items});

  /// Names the round in the device's record of what was sent, so leaving the app for WhatsApp (or being closed there)
  /// never starts it over.
  final String key;
  final TemplateKind kind;
  final List<SendItem> items;
}

Map<String, String> _groupNames(List<GroupEntry> groups) => {
  for (final g in groups) g.group.id: g.group.name,
};

/// The students marked absent on [date], in [groupId] or in any group.
Future<List<StudentRow>> absentStudents({
  required AttendanceAccess attendance,
  required StudentsAccess students,
  required GroupsAccess groups,
  required String date,
  String? groupId,
}) async {
  final ids = groupId != null
      ? [groupId]
      : [for (final g in await groups.watchAll().first) g.group.id];
  final sessions = await Future.wait([
    for (final id in ids) attendance.forSession(id, date),
  ]);
  final absent = {
    for (final s in sessions)
      for (final e in s)
        if (e.row.status == AttendanceStatus.absent) e.row.studentId,
  };
  if (absent.isEmpty) return const [];
  return [
    for (final e in await students.watch().first)
      if (absent.contains(e.student.id)) e.student,
  ];
}

/// The students whose homework of [date] was not done or not handed in, in [groupId] or in any group.
Future<List<StudentRow>> homeworkMissers({
  required HomeworkAccess homework,
  required StudentsAccess students,
  required GroupsAccess groups,
  required String date,
  String? groupId,
}) async {
  final ids = groupId != null
      ? [groupId]
      : [for (final g in await groups.watchAll().first) g.group.id];
  final sessions = await Future.wait([
    for (final id in ids) homework.forSession(id, date),
  ]);
  final missed = {
    for (final s in sessions)
      for (final e in s)
        if (e.row.status == HomeworkStatus.notDone ||
            e.row.status == HomeworkStatus.notSubmitted)
          e.row.studentId,
  };
  if (missed.isEmpty) return const [];
  return [
    for (final e in await students.watch().first)
      if (missed.contains(e.student.id)) e.student,
  ];
}

/// The homework each group owes on [date]: the last one written before it.
Future<Map<String, String>> _dueHomework(
  ClassesAccess? classes,
  String date,
) async {
  if (classes == null) return const {};
  final days = await classes.watchLogs(addDays(date, -31), date).first;
  return {
    for (final g in {for (final e in days) e.row.groupId})
      g: ?lastBefore(
        days.where((e) => e.row.groupId == g),
        date,
      ).homework?.homework,
  };
}

/// What a student owes: the months, their sum, and the booklets and books on them.
typedef Owing = ({List<String> months, Money left, List<InvoiceExtra> extras});

/// Everyone who still owes something ([studentId] alone when given), with the months and the sum. Overdue invoices only
/// when [overdue].
Future<Map<String, Owing>> owingByStudent(
  MoneyAccess money, {
  bool overdue = false,
  String? studentId,
}) async {
  final open = await money
      .watchInvoices(
        studentId: studentId,
        statuses: {InvoiceStatus.pending, InvoiceStatus.partial},
      )
      .first;
  final out = <String, Owing>{};
  for (final v in open) {
    if (v.displayRemaining.piastres <= 0 || (overdue && !v.overdue)) continue;
    final had = out[v.row.studentId];
    out[v.row.studentId] = (
      months: [...?had?.months, v.row.month]..sort(),
      left: (had?.left ?? Money.zero) + v.displayRemaining,
      extras: [...?had?.extras, ...v.extras],
    );
  }
  return out;
}

/// Whether a result can be told: the student has finished and every essay is marked.
bool _told(ExamResultRow r) =>
    r.status != ResultStatus.inProgress && r.essayState != EssayState.pending;

/// What a message about [s] alone is filled with: what they owe and their latest result. It opens on the absence notice
/// on a day they are away, else on the reminder when they owe something.
Future<SendContext> sendAboutStudent(
  StudentRow s, {
  AttendanceAccess? attendance,
  MoneyAccess? money,
  ExamResultsAccess? results,
  ExamsAccess? exams,
  FollowUpAccess? followUp,
  ClassesAccess? classes,
}) async {
  final groupId = s.groupId;
  final session = attendance == null || groupId == null
      ? const <AttendanceEntry>[]
      : await attendance.forSession(groupId, await attendance.today());
  final away = session.any(
    (e) => e.row.studentId == s.id && e.row.status == AttendanceStatus.absent,
  );
  final owing = money == null
      ? null
      : (await owingByStudent(money, studentId: s.id))[s.id];
  final last = results == null
      ? null
      : (await results.watchForStudent(s.id).first)
            .where((e) => _told(e.row))
            .firstOrNull
            ?.row;
  final exam = last == null || exams == null
      ? null
      : (await exams.watchOne(last.examId).first)?.exam;
  final month = followUp == null || attendance == null
      ? null
      : (await attendance.today()).substring(0, 7);
  final due = classes == null
      ? const <String, String>{}
      : await _dueHomework(classes, await classes.today());
  return SendContext(
    homework: due[groupId],
    kind: !away && owing != null
        ? TemplateKind.paymentReminder
        : TemplateKind.absence,
    report: month == null
        ? null
        : (
            month: month,
            record: (await followUp!.month(month))[s.id] ?? const MonthRecord(),
          ),
    months: owing?.months ?? const [],
    remaining: owing?.left,
    extras: owing?.extras ?? const [],
    examName: exam?.title,
    score: last == null ? null : resultSummaryLine(last),
  );
}

/// Builds the round for [to]. [today] is the tenant's day; [date] another day for the absent.
Future<SendRound> loadSendRound({
  required SendTo to,
  required StudentsAccess students,
  required GroupsAccess groups,
  required TeacherCopy copy,
  required String today,
  AttendanceAccess? attendance,
  HomeworkAccess? homework,
  ClassesAccess? classes,
  MoneyAccess? money,
  ExamsAccess? exams,
  ExamResultsAccess? results,
  AccessCodesAccess? accessCodes,
  FollowUpAccess? followUp,
  String? examId,
  String? groupId,
  String? date,
  String? month,
}) async {
  final names = _groupNames(await groups.watchAll().first);
  SendItem item(
    StudentRow s, {
    List<String> months = const [],
    Money? remaining,
    List<InvoiceExtra> extras = const [],
    String? examName,
    String? score,
    String? month,
    MonthRecord? record,
    String? due,
  }) => SendItem(s, {
    ...templateValues(
      student: s,
      copy: copy,
      groupName: names[s.groupId],
      month: month,
      remaining: remaining,
      extras: extras,
      examName: examName,
      score: score,
      record: record,
      homework: due,
    ),
    if (months.isNotEmpty) kVarMonth: monthsAr(months),
  });
  Future<List<StudentRow>> active() async => [
    for (final e
        in await students
            .watch(groupId: groupId, status: StudentStatus.active)
            .first)
      e.student,
  ];
  switch (to) {
    case SendTo.absent:
      final day = date ?? today;
      final list = await absentStudents(
        attendance: attendance!,
        students: students,
        groups: groups,
        date: day,
        groupId: groupId,
      );
      return SendRound(
        // One record a day: a student told from the group's roll call is not told again from the full list.
        key: 'absent:$day',
        kind: TemplateKind.absence,
        items: [for (final s in list) item(s)],
      );
    case SendTo.homework:
      final day = date ?? today;
      final list = await homeworkMissers(
        homework: homework!,
        students: students,
        groups: groups,
        date: day,
        groupId: groupId,
      );
      final due = await _dueHomework(classes, day);
      return SendRound(
        key: 'homework:$day',
        kind: TemplateKind.homework,
        items: [for (final s in list) item(s, due: due[s.groupId])],
      );
    case SendTo.owing:
      final owing = await owingByStudent(money!);
      return SendRound(
        key: 'owing:$today',
        kind: TemplateKind.paymentReminder,
        items: [
          for (final e in await students.watch().first)
            if (owing[e.student.id] case final o?)
              if (groupId == null || e.student.groupId == groupId)
                item(
                  e.student,
                  months: o.months,
                  remaining: o.left,
                  extras: o.extras,
                ),
        ],
      );
    case SendTo.group:
      return SendRound(
        key: 'group:$groupId:$today',
        kind: TemplateKind.custom,
        items: groupId == null
            ? const []
            : [for (final s in await active()) item(s)],
      );
    case SendTo.results:
      final exam = (await exams!.watchOne(examId!).first)?.exam;
      final byStudent = {
        for (final e in await results!.watchForExam(examId).first)
          if (_told(e.row)) e.row.studentId: e.row,
      };
      return SendRound(
        key: 'results:$examId',
        kind: TemplateKind.examResult,
        items: [
          for (final e in await students.watch().first)
            if (byStudent[e.student.id] case final r?)
              item(
                e.student,
                examName: exam?.title,
                score: resultSummaryLine(r),
              ),
        ],
      );
    case SendTo.report:
      final of = month ?? today.substring(0, 7);
      final records = await followUp!.month(of);
      final owing = money == null
          ? const <String, Owing>{}
          : await owingByStudent(money);
      return SendRound(
        // One record a month: the round can be done over several days, a group at a time.
        key: 'report:$of',
        kind: TemplateKind.monthReport,
        items: [
          for (final s in await active())
            if (records[s.id] case final r?)
              item(s, month: of, remaining: owing[s.id]?.left, record: r),
        ],
      );
    case SendTo.codes:
      return SendRound(
        key: 'codes',
        kind: TemplateKind.custom,
        items: [for (final s in await active()) item(s)],
      );
    case SendTo.consent:
      final missing = (await accessCodes!.missingConsents()).studentIds;
      return SendRound(
        // One record a day: who was asked yesterday and has not answered is asked again.
        key: 'consent:$today',
        kind: TemplateKind.custom,
        items: [
          for (final s in await active())
            if (missing.contains(s.id)) item(s),
        ],
      );
  }
}
