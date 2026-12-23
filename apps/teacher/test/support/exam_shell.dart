import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';

import 'fake_auth_cubit.dart';
import 'fake_exams.dart';
import 'fake_groups.dart';
import 'fake_profile.dart';
import 'fake_question_bank.dart';
import 'fake_results.dart';
import 'fake_staff.dart';
import 'fake_students.dart';
import 'fake_sync.dart';
import 'fake_templates.dart';
import 'pump_app.dart';

StudentEntry roster(String id, String name) => StudentEntry(
  StudentRow.fromJson(studentJson(id, name: name, groupId: fakeGroupId)),
  pending: false,
);

/// The real router and shell over fakes (and the given results access), at
/// [location].
class ExamShell {
  ExamShell(this.router, this.exams, this.students, this.files);

  final GoRouter router;
  final FakeExamsAccess exams;
  final FakeStudentsAccess students;
  final FakeExamFilesAccess files;
}

Future<ExamShell> pumpExamShell(
  WidgetTester tester,
  String location, {
  required ExamResultsAccess results,
  FakeExamFilesAccess? files,
  List<ExamEntry>? examList,
  String role = 'owner',
  List<String> perms = const [],
}) async {
  tallScreen(tester);
  final auth = FakeAuthCubit(readyAs(role, perms));
  final router = buildRouter(auth: auth);
  final exams = FakeExamsAccess(
    exams: examList ?? [examEntry(fakeExamId, status: 'running')],
  );
  final students = FakeStudentsAccess([
    roster(resStudent1, 'أحمد علي'),
    roster(resStudent2, 'منى سعيد'),
  ]);
  final fakeFiles = files ?? FakeExamFilesAccess();
  final sync = FakeSyncAccess()
    ..exams = exams
    ..examResults = results
    ..examFiles = fakeFiles
    ..groups = FakeGroupsAccess([
      GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
    ])
    ..students = students
    ..questionBank = FakeQuestionBankAccess()
    ..templates = FakeTemplatesAccess()
    ..profile = FakeProfileAccess(profileJson());
  await tester.pumpWidget(
    TeacherApp(
      router: router,
      auth: auth,
      sync: sync,
      staff: FakeStaffAccess(),
    ),
  );
  await tester.pumpAndSettle();
  router.go(location);
  await tester.pumpAndSettle();
  return ExamShell(router, exams, students, fakeFiles);
}

/// What the page shows of the router location (go_router pushes do not update
/// `currentConfiguration.uri`, so tests assert page presence instead).
bool shown(Key k) => find.byKey(k).evaluate().isNotEmpty;
