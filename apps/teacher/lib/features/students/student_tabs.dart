import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../core/teacher_copy.dart';
import '../../data/repos/access_codes_repository.dart';
import '../../data/repos/attendance_repository.dart';
import '../../data/repos/exam_results_repository.dart';
import '../../data/repos/exams_repository.dart';
import '../../data/repos/groups_repository.dart';
import '../../data/repos/homework_repository.dart';
import '../../data/repos/money_repository.dart';
import '../../data/repos/profile_repository.dart';
import '../../data/repos/students_repository.dart';
import 'tabs/attendance_tab.dart';
import 'tabs/exams_tab.dart';
import 'tabs/family_access_tab.dart';
import 'tabs/homework_tab.dart';
import 'tabs/money_tab.dart';
import 'tabs/profile_tab.dart';

/// What a tab of the student detail page gets.
class StudentTabContext {
  const StudentTabContext({
    required this.student,
    required this.students,
    this.groups,
    this.attendance,
    this.homework,
    this.money,
    this.examResults,
    this.exams,
    this.accessCodes,
    this.profile,
    this.copy,
    this.launch,
  });

  final StudentRow student;
  final StudentsAccess students;
  final GroupsAccess? groups;
  final AttendanceAccess? attendance;
  final HomeworkAccess? homework;
  final MoneyAccess? money;
  final ExamResultsAccess? examResults;
  final ExamsAccess? exams;

  /// Online access-codes API; null when there is no network layer (tests).
  final AccessCodesAccess? accessCodes;

  /// The billing rules, for what a month costs before it is billed.
  final ProfileAccess? profile;

  /// The teacher's title copy; null until the profile has loaded.
  final TeacherCopy? copy;

  /// Opens a link (WhatsApp); null means the platform launcher.
  final Future<bool> Function(Uri uri)? launch;
}

/// One tab of `StudentDetailPage`. The host shows it only to a holder of
/// [permission] (fails closed: an unknown permission is never held).
class StudentTab {
  const StudentTab({
    required this.id,
    required this.title,
    required this.permission,
    required this.builder,
    this.icon = Icons.circle_outlined,
    this.section = MdSection.info,
  });

  final IconData icon;
  final MdSection section;
  final String id;
  final String title;
  final String permission;
  final Widget Function(BuildContext context, StudentTabContext ctx) builder;
}

/// The tabs of the detail page, in order. Each later task adds its own tab file
/// under `tabs/` and one line here (attendance, homework, money, exams).
final List<StudentTab> kStudentTabs = [
  profileTab,
  attendanceTab,
  homeworkTab,
  moneyTab,
  examsTab,
  familyAccessTab,
];
