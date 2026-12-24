import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/core/day_label.dart';
import 'package:mudarris_teacher/core/egypt_defaults.dart';
import 'package:mudarris_teacher/core/tenant_clock.dart';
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

const _otherGroup = '00000000-0000-4000-8000-000000000002';

/// Two groups, so the teacher has to say which one.
FakeGroupsAccess groups() => FakeGroupsAccess([
  GroupEntry(GroupRow.fromJson(groupJson(fakeGroupId)), pending: false),
  GroupEntry(
    GroupRow.fromJson(groupJson(_otherGroup, name: 'مجموعة الأحد')),
    pending: false,
  ),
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
  void Function(String id, ExamMode mode)? onCreated,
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
        onCreated: onCreated,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

/// Online unless [mode] says otherwise, with the folded settings open.
Future<void> fillBasics(WidgetTester tester, {String mode = 'online'}) async {
  await tapKey(tester, 'kind:$mode');
  await tester.enterText(field('title'), 'امتحان الباب الأول');
  if (mode != 'marks') await tester.enterText(field('duration'), '45');
  await tapKey(tester, 'group:$fakeGroupId');
  if (find.byKey(const Key('subject')).evaluate().isEmpty) {
    await tapKey(tester, 'formMore');
  }
}

/// The day the app is on.
String today() => tenantToday(EgyptDefaults.timezone);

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
      expect(d.examDate, today());
      expect(d.durationMinutes, 45);
      expect(d.paperTotal, isNull);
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
      await fillBasics(tester, mode: 'paper');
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
      await tester.enterText(field('paperTotal'), '0');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text('اختار المجموعة'), findsOneWidget);
      expect(find.text('اكتب الدرجة النهائية، زي 20'), findsOneWidget);
      expect(exams.created, isEmpty);
    });

    testWidgets('a bad duration or count is refused with a message', (
      tester,
    ) async {
      final exams = FakeExamsAccess();
      await pumpForm(tester, exams);
      await fillBasics(tester);
      await tester.enterText(field('duration'), '0');
      await tester.enterText(field('questionsPerStudent'), '301');
      // Folded again: the message has to open it.
      await tapKey(tester, 'formMore');
      await tapKey(tester, 'save');
      expect(exams.created, isEmpty);
      expect(find.text('المدة من 1 لـ 600 دقيقة'), findsOneWidget);
      expect(find.text('العدد من 1 لـ 300'), findsOneWidget);
    });

    testWidgets('marks only: the group and out of how many is enough', (
      tester,
    ) async {
      final exams = FakeExamsAccess();
      final opened = <(String, ExamMode)>[];
      await pumpForm(
        tester,
        exams,
        onCreated: (id, mode) => opened.add((id, mode)),
      );
      // Nothing about questions is asked.
      expect(find.byKey(const Key('duration')), findsNothing);
      await tapKey(tester, 'formMore');
      for (final k in ['shuffleQuestions', 'questionsPerStudent']) {
        expect(find.byKey(Key(k)), findsNothing, reason: k);
      }
      await tapKey(tester, 'group:$fakeGroupId');
      await tester.enterText(field('paperTotal'), '٣٠');
      await tapKey(tester, 'save');
      final d = exams.created.single;
      expect(d.kind, 'paper');
      expect(d.paperTotal, Marks.parse('30'));
      expect(d.title, 'امتحان ${shortDayAr(today())}');
      expect(d.examDate, today());
      expect(opened.single.$2, ExamMode.marks);
    });

    testWidgets('the day is tapped on a month', (tester) async {
      final exams = FakeExamsAccess();
      await pumpForm(tester, exams);
      expect(find.text('النهارده'), findsOneWidget);
      await tapKey(tester, 'group:$fakeGroupId');
      final day = '${today().substring(0, 8)}15';
      await tapKey(tester, 'examDate');
      await tapKey(tester, 'day:$day');
      await tapKey(tester, 'save');
      expect(exams.created.single.examDate, day);
      expect(exams.created.single.title, 'امتحان ${shortDayAr(day)}');
    });

    testWidgets('the only group is chosen already', (tester) async {
      tallScreen(tester);
      final exams = FakeExamsAccess();
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          ExamFormPage(
            exams: exams,
            groups: FakeGroupsAccess([
              GroupEntry(
                GroupRow.fromJson(groupJson(fakeGroupId)),
                pending: false,
              ),
            ]),
            students: students(),
            profile: FakeProfileAccess(profileJson()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'save');
      expect(exams.created.single.groupId, fakeGroupId);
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
      await fillBasics(tester);
      expect(find.byKey(const Key('grader:$staffUuid1')), findsOneWidget);
      expect(find.byKey(const Key('grader:$staffUuid2')), findsNothing);
      expect(find.byKey(const Key('grader:$staffUuid3')), findsOneWidget);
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
      'without manage_employees the staff list is never fetched, and the page says who can choose',
      (tester) async {
        final fresh = FakeStaffAccess([member(staffUuid1)]);
        await pumpForm(
          tester,
          FakeExamsAccess(),
          role: 'assistant',
          perms: const ['create_exams'],
          staff: fresh,
        );
        expect(fresh.lists, 0);
        await fillBasics(tester);
        expect(find.byKey(const Key('grader:$staffUuid1')), findsNothing);
        expect(find.textContaining('صلاحية المساعدين'), findsOneWidget);
        expect(find.byKey(const Key('retryGraders')), findsNothing);
      },
    );

    testWidgets('a list that did not load is asked for again', (tester) async {
      final staff = FakeStaffAccess([member(staffUuid1)])
        ..listError = NetworkException('offline');
      final exams = FakeExamsAccess();
      await pumpForm(tester, exams, staff: staff);
      await fillBasics(tester);
      expect(find.textContaining('مقدرناش نجيب مساعدينك'), findsOneWidget);
      staff.listError = null;
      await tester.ensureVisible(find.byKey(const Key('retryGraders')));
      await tester.tap(find.byKey(const Key('retryGraders')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('gradersNote')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('grader:$staffUuid1')));
      await tester.tap(find.byKey(const Key('grader:$staffUuid1')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('save')));
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(
        [for (final g in exams.created.single.settings.essayGraders) g.staffId],
        [staffUuid1],
      );
    });

    testWidgets('a teacher with no assistants is told who corrects', (
      tester,
    ) async {
      await pumpForm(tester, FakeExamsAccess(), staff: FakeStaffAccess());
      await fillBasics(tester);
      expect(find.textContaining('هتستنى تصحيحك إنت'), findsOneWidget);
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
      await tapKey(tester, 'formMore');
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
      await tapKey(tester, 'formMore');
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
      'add: saving an exam goes on to its questions, or to its marks',
      (tester) async {
        for (final (mode, path) in [
          ('online', 'questions'),
          ('marks', 'paper'),
        ]) {
          await pump(tester, kExamsRoute);
          expect(find.text('امتحان الشهر'), findsOneWidget);
          await tester.tap(find.byKey(const Key('addExam')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('save')), findsOneWidget);
          await fillBasics(tester, mode: mode);
          await tapKey(tester, 'save');
          final d = exams.created.single;
          expect(d.title, 'امتحان الباب الأول');
          expect(router.state.uri.path, startsWith('$kExamsRoute/'));
          expect(router.state.uri.path, endsWith('/$path'), reason: mode);
          // Back goes to the list, not to the form.
          router.pop();
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('save')), findsNothing);
        }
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
