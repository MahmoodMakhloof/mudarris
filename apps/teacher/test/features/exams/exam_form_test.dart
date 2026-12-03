import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/exams/exam_form_page.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_question_bank.dart';
import '../../support/fake_staff.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _s3 = '00000000-0000-4000-8000-0000000000a3';

Finder field(String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));

FakeGroupsAccess groups() => FakeGroupsAccess([
  GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
]);

FakeStudentsAccess students() => FakeStudentsAccess([
  for (final (id, name) in [(_s1, 'أحمد'), (_s2, 'منى'), (_s3, 'سارة')])
    StudentEntry(
      StudentRow.fromJson(studentJson(id, name: name, groupId: fakeGroupId)),
      pending: false,
    ),
]);

Future<void> pumpForm(
  WidgetTester tester,
  FakeExamsAccess exams, {
  String role = 'owner',
  List<String> perms = const [],
  FakeStaffAccess? staff,
  String? examId,
}) async {
  tallScreen(tester);
  await tester.pumpWidget(
    wrapApp(
      FakeAuthCubit(readyAs(role, perms)),
      ExamFormPage(
        exams: exams,
        groups: groups(),
        students: students(),
        staff: staff,
        profile: FakeProfileAccess(profileJson()),
        examId: examId,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> fillBasics(WidgetTester tester) async {
  await tester.enterText(field('title'), 'امتحان الباب الأول');
  await tester.enterText(field('examDate'), '2026-12-10');
  await tester.enterText(field('duration'), '45');
  await tester.tap(find.byKey(const Key('group:$fakeGroupId')));
  await tester.pump();
}

void main() {
  group('routes: /more/exams/* match by section prefix', () {
    final viewer = readyAs('assistant', const ['view_exams']);
    final author = readyAs('assistant', const ['view_exams', 'create_exams']);
    final cashier = readyAs('cashier', const [
      'view_students',
      'collect_payments',
    ]);
    final owner = readyAs('owner');
    const id = fakeExamId;
    final authoring = [
      kNewExamRoute,
      examEditRoute(id),
      examQuestionsRoute(id),
    ];

    test('the permission of each nested page', () {
      for (final p in authoring) {
        expect(examsNestedPermission(p), 'create_exams', reason: p);
      }
      expect(examsNestedPermission(examRoute(id)), 'view_exams');
      for (final p in [
        '$kExamsRoute/zzz',
        '$kExamsRoute/$id/zzz',
        '$kExamsRoute/bank',
        kExamsRoute,
      ]) {
        expect(examsNestedPermission(p), isNull, reason: p);
      }
    });

    test(
      'create_exams + view_exams reaches the list, control, form, picker',
      () {
        for (final p in [kExamsRoute, examRoute(id), ...authoring]) {
          expect(authRedirect(author, p), isNull, reason: p);
        }
      },
    );

    test(
      'view_exams alone reaches the list and control, the form goes back to the list',
      () {
        expect(authRedirect(viewer, kExamsRoute), isNull);
        expect(authRedirect(viewer, examRoute(id)), isNull);
        for (final p in authoring) {
          expect(authRedirect(viewer, p), kExamsRoute, reason: p);
        }
      },
    );

    test(
      'a cashier (no view_exams, no create_exams) cannot reach any of it',
      () {
        for (final p in [kExamsRoute, examRoute(id), ...authoring]) {
          expect(authRedirect(cashier, p), '/more', reason: p);
        }
      },
    );

    test(
      'the owner reaches everything; an unknown page goes to the section',
      () {
        for (final p in [kExamsRoute, examRoute(id), ...authoring]) {
          expect(authRedirect(owner, p), isNull, reason: p);
        }
        expect(authRedirect(owner, '$kExamsRoute/zzz'), kExamsRoute);
      },
    );

    test('the question bank is still held to create_exams', () {
      expect(authRedirect(viewer, '$kExamsRoute/bank'), '/more');
      expect(authRedirect(author, '$kExamsRoute/bank'), isNull);
    });
  });

  group('the form is gated by create_exams (fails closed)', () {
    testWidgets('a cashier sees no form, no save, and nothing is created', (
      tester,
    ) async {
      final exams = FakeExamsAccess();
      await pumpForm(
        tester,
        exams,
        role: 'cashier',
        perms: const ['view_students', 'collect_payments'],
      );
      expect(find.byKey(const Key('save')), findsNothing);
      expect(find.byKey(const Key('title')), findsNothing);
      expect(exams.created, isEmpty);
    });

    testWidgets('view_exams alone sees no form either', (tester) async {
      await pumpForm(
        tester,
        FakeExamsAccess(),
        role: 'assistant',
        perms: const ['view_exams'],
      );
      expect(find.byKey(const Key('save')), findsNothing);
    });

    testWidgets('create_exams shows the form', (tester) async {
      await pumpForm(
        tester,
        FakeExamsAccess(),
        role: 'assistant',
        perms: const ['create_exams'],
      );
      expect(find.byKey(const Key('save')), findsOneWidget);
    });
  });

  group('create', () {
    testWidgets('saves the basics and the default settings', (tester) async {
      final exams = FakeExamsAccess();
      await pumpForm(tester, exams);
      await fillBasics(tester);
      await tester.tap(find.byKey(const Key('term:term1')));
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final d = exams.created.single;
      expect(d.kind, 'online');
      expect(d.groupId, fakeGroupId);
      expect(d.title, 'امتحان الباب الأول');
      expect(d.subject, 'math');
      expect(d.term, 'term1');
      expect(d.examDate, '2026-12-10');
      expect(d.durationMinutes, 45);
      expect(d.settings.allowBack, isTrue);
      expect(d.settings.shuffleQuestions, isFalse);
      expect(d.settings.questionsPerStudent, isNull);
      expect(d.settings.participantStudentIds, isEmpty);
    });

    testWidgets('random counts, switches and paper kind go through', (
      tester,
    ) async {
      final exams = FakeExamsAccess();
      await pumpForm(tester, exams);
      await fillBasics(tester);
      await tester.tap(find.byKey(const Key('kind:paper')));
      await tester.tap(find.byKey(const Key('shuffleQuestions')));
      await tester.tap(find.byKey(const Key('shuffleOptions')));
      await tester.tap(find.byKey(const Key('allowBack')));
      await tester.enterText(field('questionsPerStudent'), '10');
      await tester.enterText(field('essaysPerStudent'), '2');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final d = exams.created.single;
      expect(d.kind, 'paper');
      expect(d.settings.shuffleQuestions, isTrue);
      expect(d.settings.shuffleOptions, isTrue);
      expect(d.settings.allowBack, isFalse);
      expect(d.settings.questionsPerStudent, 10);
      expect(d.settings.essaysPerStudent, 2);
    });

    testWidgets(
      'participants, smart (with hardCount), bonus and show-wrong subsets',
      (tester) async {
        final exams = FakeExamsAccess();
        await pumpForm(tester, exams);
        await fillBasics(tester);

        Future<void> subset(String button, List<String> ids) async {
          await tester.ensureVisible(find.byKey(Key(button)));
          await tester.tap(find.byKey(Key(button)));
          await tester.pumpAndSettle();
          for (final id in ids) {
            await tester.tap(find.byKey(Key('pick:$id')));
            await tester.pump();
          }
        }

        await subset('participants', [_s1, _s2]);
        await tester.tap(find.byKey(const Key('subsetDone')));
        await tester.pumpAndSettle();
        await subset('smartStudents', [_s1, _s3]);
        await tester.enterText(field('hard:$_s1'), '3');
        await tester.tap(find.byKey(const Key('subsetDone')));
        await tester.pumpAndSettle();
        await subset('bonusStudents', [_s2]);
        await tester.tap(find.byKey(const Key('subsetDone')));
        await tester.pumpAndSettle();
        await subset('showWrong', [_s3]);
        await tester.tap(find.byKey(const Key('subsetDone')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('save')));
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        final s = exams.created.single.settings;
        expect(s.participantStudentIds, [_s1, _s2]);
        expect(
          [for (final x in s.smartStudents) (x.studentId, x.hardCount)],
          [(_s1, 3), (_s3, null)],
        );
        expect(s.bonusStudentIds, [_s2]);
        expect(s.showWrongAnswersStudentIds, [_s3]);
      },
    );

    testWidgets('an incomplete form stays put with messages', (tester) async {
      final exams = FakeExamsAccess();
      await pumpForm(tester, exams);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text('اكتب عنوان الامتحان'), findsOneWidget);
      expect(find.text('اختر المجموعة'), findsOneWidget);
      expect(find.text('اكتب التاريخ بصيغة 2026-12-10'), findsOneWidget);
      expect(exams.created, isEmpty);
    });

    testWidgets('a bad date or duration or count is refused with a message', (
      tester,
    ) async {
      final exams = FakeExamsAccess();
      await pumpForm(tester, exams);
      await fillBasics(tester);
      await tester.enterText(field('examDate'), '2026-02-30');
      await tester.enterText(field('duration'), '0');
      await tester.enterText(field('questionsPerStudent'), '301');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(exams.created, isEmpty);
      expect(find.text('اكتب التاريخ بصيغة 2026-12-10'), findsOneWidget);
      expect(find.text('المدة من 1 إلى 600 دقيقة'), findsOneWidget);
      expect(find.text('العدد من 1 إلى 300'), findsOneWidget);
    });
  });

  group('essay graders', () {
    final staff = FakeStaffAccess([
      member(staffUuid1, name: 'سلمى'),
      member(staffUuid2, name: 'مها', status: 'disabled'),
      member(staffUuid3, name: 'هدى'),
    ]);

    testWidgets('a manage_employees holder picks among the ACTIVE staff only', (
      tester,
    ) async {
      final exams = FakeExamsAccess();
      await pumpForm(
        tester,
        exams,
        role: 'supervisor',
        perms: const ['create_exams', 'manage_employees'],
        staff: staff,
      );
      expect(find.byKey(const Key('grader:$staffUuid1')), findsOneWidget);
      expect(find.byKey(const Key('grader:$staffUuid2')), findsNothing);
      expect(find.byKey(const Key('grader:$staffUuid3')), findsOneWidget);
      await fillBasics(tester);
      await tester.ensureVisible(find.byKey(const Key('grader:$staffUuid3')));
      await tester.tap(find.byKey(const Key('grader:$staffUuid3')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('save')));
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(
        [for (final g in exams.created.single.settings.essayGraders) g.staffId],
        [staffUuid3],
      );
    });

    testWidgets(
      'without manage_employees the staff list is never fetched; an id field is offered',
      (tester) async {
        final fresh = FakeStaffAccess([member(staffUuid1)]);
        final exams = FakeExamsAccess();
        await pumpForm(
          tester,
          exams,
          role: 'assistant',
          perms: const ['create_exams'],
          staff: fresh,
        );
        expect(fresh.lists, 0);
        expect(find.byKey(const Key('grader:$staffUuid1')), findsNothing);
        expect(find.byKey(const Key('graderId')), findsOneWidget);
        await fillBasics(tester);
        await tester.ensureVisible(find.byKey(const Key('graderId')));
        await tester.enterText(field('graderId'), 'not-a-uuid');
        await tester.tap(find.byKey(const Key('addGrader')));
        await tester.pump();
        expect(find.text('معرّف المساعد غير صحيح'), findsOneWidget);
        await tester.enterText(field('graderId'), staffUuid1);
        await tester.tap(find.byKey(const Key('addGrader')));
        await tester.pump();
        expect(find.byKey(const Key('removeGrader:$staffUuid1')), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('save')));
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        expect(
          [
            for (final g in exams.created.single.settings.essayGraders)
              g.staffId,
          ],
          [staffUuid1],
        );
      },
    );

    testWidgets('a failed staff list degrades to the id field', (tester) async {
      final broken = FakeStaffAccess()
        ..listError = const ApiException(
          status: 403,
          code: 'forbidden',
          message: 'x',
        );
      await pumpForm(
        tester,
        FakeExamsAccess(),
        role: 'supervisor',
        perms: const ['create_exams', 'manage_employees'],
        staff: broken,
      );
      expect(find.byKey(const Key('graderId')), findsOneWidget);
    });
  });

  group('edit', () {
    testWidgets('sends only the changed fields', (tester) async {
      final exams = FakeExamsAccess(
        exams: [examEntry(fakeExamId, title: 'قديم', status: 'ready')],
      );
      await pumpForm(tester, exams, examId: fakeExamId);
      expect(tester.widget<TextField>(field('title')).controller!.text, 'قديم');
      await tester.enterText(field('title'), 'جديد');
      await tester.enterText(field('questionsPerStudent'), '5');
      await tester.ensureVisible(find.byKey(const Key('save')));
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(exams.patches.single.$1, fakeExamId);
      expect(exams.patches.single.$2, {
        'title': 'جديد',
        'questionsPerStudent': 5,
      });
    });

    testWidgets('once running, the locked fields are disabled and not sent', (
      tester,
    ) async {
      final exams = FakeExamsAccess(
        exams: [examEntry(fakeExamId, status: 'running')],
      );
      await pumpForm(tester, exams, examId: fakeExamId);
      expect(
        tester.widget<TextField>(field('questionsPerStudent')).enabled,
        isFalse,
      );
      expect(find.byKey(const Key('kind:paper')), findsNothing);
      expect(find.byKey(const Key('lockedNote')), findsOneWidget);
      await tester.enterText(field('title'), 'عنوان آخر');
      await tester.ensureVisible(find.byKey(const Key('save')));
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(exams.patches.single.$2, {'title': 'عنوان آخر'});
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeExamsAccess exams;

    Future<void> pump(
      WidgetTester tester,
      String location, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs(role, perms));
      router = buildRouter(auth: auth);
      exams = FakeExamsAccess(exams: [examEntry(fakeExamId)]);
      final sync = FakeSyncAccess()
        ..exams = exams
        ..groups = groups()
        ..students = students()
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
      'add: the list opens the form, saving closes it back to the list',
      (tester) async {
        await pump(tester, kExamsRoute);
        expect(find.text('امتحان الشهر'), findsOneWidget);
        await tester.tap(find.byKey(const Key('addExam')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('save')), findsOneWidget);
        await fillBasics(tester);
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        expect(exams.created.single.title, 'امتحان الباب الأول');
        expect(find.byKey(const Key('save')), findsNothing);
        expect(find.byKey(const Key('addExam')), findsOneWidget);
      },
    );

    testWidgets('a cashier deep-linking to the form lands on /more', (
      tester,
    ) async {
      await pump(
        tester,
        kNewExamRoute,
        role: 'cashier',
        perms: const ['view_students', 'collect_payments'],
      );
      expect(find.byKey(const Key('save')), findsNothing);
      expect(find.byKey(const Key('title')), findsNothing);
    });

    testWidgets('a viewer deep-linking to the form lands on the list', (
      tester,
    ) async {
      await pump(
        tester,
        examEditRoute(fakeExamId),
        role: 'assistant',
        perms: const ['view_exams'],
      );
      expect(find.byKey(const Key('save')), findsNothing);
      expect(find.byKey(const Key('addExam')), findsNothing);
      expect(find.text('امتحان الشهر'), findsOneWidget);
    });
  });
}
