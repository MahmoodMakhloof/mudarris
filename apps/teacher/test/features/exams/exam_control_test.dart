import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/features/exams/exam_control_page.dart';
import 'package:mudarris_teacher/features/exams/exam_questions_picker.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';
import 'package:mudarris_teacher/features/exams/exams_list_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exam_results.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_question_bank.dart';
import '../../support/fake_results.dart';
import '../../support/fake_staff.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _runner = ['view_exams', 'run_exams'];

Set<String> statusButtons() => {
  for (final s in ['draft', 'ready', 'running', 'paused', 'finished'])
    if (find.byKey(Key('status:$s')).evaluate().isNotEmpty) s,
};

Future<FakeExamsAccess> pumpControl(
  WidgetTester tester, {
  String status = 'ready',
  String kind = 'online',
  String role = 'assistant',
  List<String> perms = _runner,
  int questions = 10,
  ExamResultsAccess? results,
}) async {
  tallScreen(tester);
  final exams = FakeExamsAccess(
    exams: [
      examEntry(
        fakeExamId,
        status: status,
        kind: kind,
        questionCount: questions,
      ),
    ],
  );
  await tester.pumpWidget(
    wrapApp(
      FakeAuthCubit(readyAs(role, perms)),
      ExamControlPage(
        exams: exams,
        examId: fakeExamId,
        results: results,
        groups: FakeGroupsAccess([
          GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
        ]),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return exams;
}

void main() {
  group('the status menu offers only the allowed transitions', () {
    testWidgets('ready: exactly draft and running', (tester) async {
      await pumpControl(tester, status: 'ready');
      expect(statusButtons(), {'draft', 'running'});
    });

    testWidgets('a paper exam runs nothing: only the way back is a move', (
      tester,
    ) async {
      final exams = await pumpControl(tester, status: 'ready', kind: 'paper');
      expect(statusButtons(), isEmpty);
      await tester.tap(find.byKey(const Key('paperDraft')));
      await tester.pumpAndSettle();
      expect(exams.statuses.single, (fakeExamId, ExamStatus.draft));
    });

    testWidgets('each other status follows the server table', (tester) async {
      final expected = {
        'draft': {'ready'},
        'running': {'paused', 'finished'},
        'paused': {'running', 'finished'},
        'finished': {'running'},
      };
      for (final e in expected.entries) {
        await pumpControl(tester, status: e.key);
        expect(statusButtons(), e.value, reason: e.key);
      }
    });

    testWidgets('an exam without questions offers them first, and no move', (
      tester,
    ) async {
      await pumpControl(
        tester,
        status: 'draft',
        questions: 0,
        perms: const ['view_exams', 'create_exams', 'run_exams'],
      );
      expect(find.byKey(const Key('firstQuestions')), findsOneWidget);
      expect(find.byKey(const Key('pickQuestions')), findsNothing);
      expect(statusButtons(), isEmpty);
    });

    testWidgets('a draft paper exam has one step: make it ready to print', (
      tester,
    ) async {
      final exams = await pumpControl(tester, status: 'draft', kind: 'paper');
      expect(statusButtons(), isEmpty);
      expect(find.byKey(const Key('paperPrint')), findsNothing);
      await tester.tap(find.byKey(const Key('paperReady')));
      await tester.pumpAndSettle();
      expect(exams.statuses.single, (fakeExamId, ExamStatus.ready));
      expect(find.byKey(const Key('paperPrint')), findsOneWidget);
    });

    testWidgets('without run_exams no status button is shown', (tester) async {
      await pumpControl(
        tester,
        status: 'ready',
        perms: const ['view_exams', 'create_exams'],
      );
      expect(statusButtons(), isEmpty);
    });

    testWidgets('tapping a transition calls setStatus', (tester) async {
      final exams = await pumpControl(tester, status: 'ready');
      await tester.tap(find.byKey(const Key('status:running')));
      await tester.pumpAndSettle();
      expect(exams.statuses.single, (fakeExamId, ExamStatus.running));
      expect(statusButtons(), {'paused', 'finished'});
    });

    testWidgets('a refusal is shown in Arabic, never raw', (tester) async {
      final exams = await pumpControl(tester, status: 'ready');
      exams.saveError = ArgumentError('English text');
      await tester.tap(find.byKey(const Key('status:running')));
      await tester.pumpAndSettle();
      expect(find.text('الحالة متغيّرتش. جرّب تاني.'), findsOneWidget);
      expect(find.textContaining('English'), findsNothing);
    });
  });

  group('a paper exam: print, mark, show the families', () {
    const marker = ['view_exams', 'run_exams', 'grade_exams'];

    testWidgets('its steps are there in order, and showing the result waits '
        'for a marked paper', (tester) async {
      final results = FakeExamResultsAccess();
      final exams = await pumpControl(
        tester,
        kind: 'paper',
        perms: marker,
        results: results,
      );
      double top(String k) => tester.getTopLeft(find.byKey(Key(k))).dy;
      expect(top('paperPrint'), lessThan(top('paperScan')));
      expect(top('paperScan'), lessThan(top('paperEntry')));
      expect(find.byKey(const Key('paperFinish')), findsNothing);
      results.put(resultEntry(resStudent1, source: 'paper'));
      await tester.pumpAndSettle();
      expect(find.text('اتسجّل 1'), findsOneWidget);
      // The questions are not changed under papers that are already marked.
      expect(find.byKey(const Key('paperDraft')), findsNothing);
      await tester.tap(find.byKey(const Key('paperFinish')));
      await tester.pumpAndSettle();
      // The families see it from here: it asks first.
      expect(exams.statuses, isEmpty);
      await tester.tap(find.byKey(const Key('confirmFinish')));
      await tester.pumpAndSettle();
      expect(exams.statuses.single, (fakeExamId, ExamStatus.finished));
      expect(find.byKey(const Key('paperFinish')), findsNothing);
      expect(find.text('النتيجة ظهرت'), findsOneWidget);
      // And back, when a mark was wrong.
      await tester.tap(find.byKey(const Key('paperHide')));
      await tester.pumpAndSettle();
      expect(exams.statuses.last, (fakeExamId, ExamStatus.running));
      expect(find.text('بيتصحّح'), findsOneWidget);
    });

    testWidgets('printing needs run_exams, marking needs grade_exams', (
      tester,
    ) async {
      await pumpControl(tester, kind: 'paper', perms: _runner);
      expect(find.byKey(const Key('paperPrint')), findsOneWidget);
      expect(find.byKey(const Key('paperScan')), findsNothing);
      expect(find.byKey(const Key('paperEntry')), findsNothing);
      await pumpControl(
        tester,
        kind: 'paper',
        perms: const ['view_exams', 'grade_exams'],
      );
      expect(find.byKey(const Key('paperPrint')), findsNothing);
      expect(find.byKey(const Key('paperScan')), findsOneWidget);
      expect(find.byKey(const Key('paperEntry')), findsOneWidget);
    });

    testWidgets('an exam on phones can be printed for who has none', (
      tester,
    ) async {
      await pumpControl(
        tester,
        status: 'ready',
        perms: [...marker, 'view_results'],
      );
      expect(find.byKey(const Key('printExam')), findsOneWidget);
      expect(find.byKey(const Key('paperEntry')), findsOneWidget);
      // Its questions can still change: nothing to print yet.
      await pumpControl(
        tester,
        status: 'draft',
        perms: [...marker, 'view_results'],
      );
      expect(find.byKey(const Key('printExam')), findsNothing);
    });
  });

  group('actions are gated', () {
    testWidgets('edit, questions and delete need create_exams', (tester) async {
      await pumpControl(tester, perms: _runner);
      for (final k in ['editExam', 'pickQuestions', 'deleteExam']) {
        expect(find.byKey(Key(k)), findsNothing, reason: k);
      }
      await pumpControl(
        tester,
        perms: const ['view_exams', 'create_exams', 'run_exams'],
      );
      for (final k in ['editExam', 'pickQuestions', 'deleteExam']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
    });

    testWidgets('without view_exams nothing of the exam is shown', (
      tester,
    ) async {
      await pumpControl(
        tester,
        role: 'cashier',
        perms: const ['collect_payments'],
      );
      expect(find.text('امتحان الشهر'), findsNothing);
      expect(statusButtons(), isEmpty);
    });
  });

  group('the list', () {
    testWidgets('shows the exams, add needs create_exams', (tester) async {
      tallScreen(tester);
      final exams = FakeExamsAccess(
        exams: [
          examEntry(fakeExamId, title: 'أول', status: 'running'),
          examEntry(fakeExamId2, title: 'ثان', pending: true),
        ],
      );
      Future<void> pumpList(List<String> perms) => tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('assistant', perms)),
          ExamsListPage(exams: exams),
        ),
      );
      await pumpList(const ['view_exams']);
      await tester.pumpAndSettle();
      expect(find.text('أول'), findsOneWidget);
      expect(find.text('ثان'), findsOneWidget);
      expect(find.text('لسه بيتزامن'), findsOneWidget);
      expect(find.byKey(const Key('addExam')), findsNothing);
      await pumpList(const ['view_exams', 'create_exams']);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addExam')), findsOneWidget);
    });

    testWidgets('without view_exams the list is not shown', (tester) async {
      tallScreen(tester);
      final exams = FakeExamsAccess(exams: [examEntry(fakeExamId)]);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('cashier', const ['collect_payments'])),
          ExamsListPage(exams: exams),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('امتحان الشهر'), findsNothing);
    });

    testWidgets('empty: says so', (tester) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          ExamsListPage(exams: FakeExamsAccess()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('لسه مفيش امتحانات'), findsOneWidget);
    });
  });

  group('under the real router shell', () {
    late GoRouter router;
    late FakeExamsAccess exams;

    Future<void> pump(
      WidgetTester tester,
      String location, {
      String status = 'running',
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      final auth = FakeAuthCubit(readyAs(role, perms));
      router = buildRouter(auth: auth);
      exams = FakeExamsAccess(exams: [examEntry(fakeExamId, status: status)]);
      final sync = FakeSyncAccess()
        ..exams = exams
        ..groups = FakeGroupsAccess([
          GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
        ])
        ..students = FakeStudentsAccess()
        ..questionBank = FakeQuestionBankAccess()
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
    }

    testWidgets(
      'list > control: a tap opens it, status moves through the menu',
      (tester) async {
        await pump(tester, kExamsRoute);
        await tester.tap(find.text('امتحان الشهر'));
        await tester.pumpAndSettle();
        expect(statusButtons(), {'paused', 'finished'});
        await tester.tap(find.byKey(const Key('status:paused')));
        await tester.pumpAndSettle();
        expect(exams.statuses.single, (fakeExamId, ExamStatus.paused));
        expect(statusButtons(), {'running', 'finished'});
      },
    );

    testWidgets(
      'finishing asks first, and the dialog closes on its own context',
      (tester) async {
        await pump(tester, examRoute(fakeExamId));
        await tester.tap(find.byKey(const Key('status:finished')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('confirmFinish')), findsOneWidget);
        // Cancel: nothing happens and the page is still there.
        await tester.tap(find.text('إلغاء'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('confirmFinish')), findsNothing);
        expect(exams.statuses, isEmpty);
        expect(find.byKey(const Key('status:finished')), findsOneWidget);
        await tester.tap(find.byKey(const Key('status:finished')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirmFinish')));
        await tester.pumpAndSettle();
        expect(exams.statuses.single, (fakeExamId, ExamStatus.finished));
        expect(find.byKey(const Key('confirmFinish')), findsNothing);
        expect(statusButtons(), {'running'});
      },
    );

    testWidgets(
      'delete asks first; confirming removes it and leaves the page',
      (tester) async {
        await pump(tester, kExamsRoute);
        await tester.tap(find.text('امتحان الشهر'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('deleteExam')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('confirmDelete')), findsOneWidget);
        await tester.tap(find.text('إلغاء'));
        await tester.pumpAndSettle();
        expect(exams.deleted, isEmpty);
        await tester.tap(find.byKey(const Key('deleteExam')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirmDelete')));
        await tester.pumpAndSettle();
        expect(exams.deleted, [fakeExamId]);
        expect(find.byKey(const Key('confirmDelete')), findsNothing);
        expect(find.byKey(const Key('addExam')), findsOneWidget);
        expect(find.text('امتحان الشهر'), findsNothing);
      },
    );

    testWidgets('edit and questions buttons push their pages', (tester) async {
      await pump(tester, examRoute(fakeExamId), status: 'draft');
      await tester.tap(find.byKey(const Key('editExam')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save')), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('firstQuestions')));
      await tester.pumpAndSettle();
      expect(find.byType(ExamQuestionsPicker), findsOneWidget);
    });
  });
}
