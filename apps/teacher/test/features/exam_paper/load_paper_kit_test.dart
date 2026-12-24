import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/features/exam_paper/load_paper_kit.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';

import '../../support/exam_shell.dart';
import '../../support/fake_exam_results.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_results.dart';
import '../../support/fake_students.dart';

void main() {
  late FakeExamFilesAccess files;

  setUp(() {
    files = FakeExamFilesAccess(
      questionsFile: buildFile('questions', [fileQuestion(resQ1, 1)]),
    );
  });

  ExamEntry exam({List<String> participants = const []}) => ExamEntry(
    ExamRow.fromJson(
      examJson(
        fakeExamId,
        status: 'ready',
        kind: 'paper',
        participants: participants,
      ),
    ),
    pending: false,
  );

  load(ExamEntry entry) => loadPaperKit(
    examId: fakeExamId,
    exams: FakeExamsAccess(exams: [entry]),
    files: files,
    students: FakeStudentsAccess([
      roster(resStudent2, 'منى سعيد'),
      roster(resStudent1, 'أحمد علي'),
    ]),
    profile: FakeProfileAccess(profileJson()),
    groups: FakeGroupsAccess([
      GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
    ]),
  );

  test(
    'the class by name, its group, and the questions from the phone',
    () async {
      final kit = await load(exam());
      expect([for (final s in kit.roster) s.name], ['أحمد علي', 'منى سعيد']);
      expect(kit.group!.name, 'ثالثة ثانوي');
      expect(files.calls, ['local:questions']);
    },
  );

  test('only who the exam is for', () async {
    final kit = await load(exam(participants: const [resStudent2]));
    expect(kit.roster.single.id, resStudent2);
  });

  test('questions that are not here yet are fetched', () async {
    files.localMissing = true;
    await load(exam());
    expect(files.calls, ['local:questions', 'questions']);
    files.questionsError = const ExamFileFetchError(500);
    await expectLater(load(exam()), throwsA(isA<ExamFileFetchError>()));
  });

  testWidgets('the exam page leads to both pages, and back', (tester) async {
    final shell = await pumpExamShell(
      tester,
      examRoute(fakeExamId),
      results: FakeExamResultsAccess(),
      files: files,
      examList: [
        ExamEntry(
          ExamRow.fromJson(
            examJson(
              fakeExamId,
              status: 'ready',
              kind: 'paper',
              questionCount: 1,
            ),
          ),
          pending: false,
        ),
      ],
    );
    await tester.tap(find.byKey(const Key('paperPrint')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('printSummary')), findsOneWidget);
    shell.router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('paperEntry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('paperStudent:$resStudent1')), findsOneWidget);
  });

  test('printing needs run_exams, the camera grade_exams', () {
    expect(examsNestedPermission(examPrintRoute(fakeExamId)), 'run_exams');
    expect(examsNestedPermission(examScanRoute(fakeExamId)), 'grade_exams');
  });
}
