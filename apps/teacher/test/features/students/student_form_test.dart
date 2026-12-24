import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/core/tenant_clock.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/cards/card_preview.dart';
import 'package:mudarris_teacher/features/cards/print_cards_page.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_form_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/students/students_list_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/ffi_db_opener.dart';
import '../../support/pump_app.dart';

const _id = '00000000-0000-4000-8000-0000000000a1';
const _id2 = '00000000-0000-4000-8000-0000000000a2';

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

Finder field(String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));

/// Opens (or folds) what a form keeps under «تفاصيل أكتر».
Future<void> openMore(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('formMore')));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('create form', () {
    testWidgets('Arabic-digit phone is canonical, empty parent phone is null', (
      tester,
    ) async {
      tallScreen(tester);
      final students = FakeStudentsAccess();
      await tester.pumpWidget(
        app(StudentFormPage(students: students, groups: FakeGroupsAccess())),
      );
      await tester.pumpAndSettle();
      await tester.enterText(field('name'), ' أحمد ');
      await openMore(tester);
      await tester.enterText(field('phone'), '٠١٠١٢٣٤٥٦٧٨');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final d = students.created.single;
      expect(d.name, 'أحمد');
      expect(d.phone, '01012345678');
      expect(d.parentPhone, isNull);
    });

    testWidgets('end to end: the outbox payload', (tester) async {
      tallScreen(tester);
      await tester.runAsync(() async {
        final db = await FfiDbOpener().open('t1');
        final outbox = Outbox(db);
        final repo = StudentsRepository(db: db, outbox: outbox);
        await tester.pumpWidget(
          app(StudentFormPage(students: repo, groups: FakeGroupsAccess())),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.enterText(field('name'), 'منى');
        await openMore(tester);
        await tester.enterText(field('phone'), '٠١٠١٢٣٤٥٦٧٨');
        await tester.tap(find.byKey(const Key('save')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        final p = (await outbox.pending()).single.payloadMap;
        expect(p['phone'], '01012345678');
        expect(p['parentPhone'], isNull);
        expect(
          RegExp(r'^[0-9A-HJKMNP-TV-Z]{8}$').hasMatch(p['cardCode'] as String),
          isTrue,
        );
        await db.close();
      });
    });

    testWidgets('a blank name and a bad phone are refused, nothing is sent', (
      tester,
    ) async {
      tallScreen(tester);
      final students = FakeStudentsAccess();
      await tester.pumpWidget(
        app(StudentFormPage(students: students, groups: FakeGroupsAccess())),
      );
      await tester.pumpAndSettle();
      await openMore(tester);
      await tester.enterText(field('phone'), '123');
      await openMore(tester); // folded again: the error opens it
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text('اكتب اسم الطالب'), findsOneWidget);
      expect(find.text('اكتب رقم موبايل مصري صحيح'), findsOneWidget);
      expect(students.created, isEmpty);
    });

    testWidgets(
      'opened from a group it joins that group; the next student too',
      (tester) async {
        tallScreen(tester);
        const g1 = '00000000-0000-4000-8000-000000000001';
        const g2 = '00000000-0000-4000-8000-000000000002';
        final students = FakeStudentsAccess();
        await tester.pumpWidget(
          app(
            StudentFormPage(
              students: students,
              groups: FakeGroupsAccess([
                for (final (id, name) in [(g1, 'السبت'), (g2, 'الأحد')])
                  GroupEntry(
                    GroupRow.fromJson(groupJson(id, name: name)),
                    pending: false,
                  ),
              ]),
              groupId: g2,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(field('name'), 'أحمد');
        await tester.enterText(field('parentPhone'), '01012345678');
        await tester.tap(find.byKey(const Key('saveAndNext')));
        await tester.pumpAndSettle();
        expect(find.text('اتضاف أحمد'), findsOneWidget);
        expect(tester.widget<TextField>(field('name')).controller!.text, '');
        expect(
          tester.widget<TextField>(field('parentPhone')).controller!.text,
          '',
        );
        await tester.enterText(field('name'), 'منى');
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        expect([for (final d in students.created) d.name], ['أحمد', 'منى']);
        expect([for (final d in students.created) d.groupId], [g2, g2]);
        expect(students.created.last.parentPhone, isNull);
      },
    );

    testWidgets(
      'a new student late in the month: half of it unless the teacher '
      'says otherwise, and never asked when nothing is due',
      (tester) async {
        phoneClock = () => DateTime.utc(2026, 12, 24, 10);
        addTearDown(() => phoneClock = DateTime.now);
        tallScreen(tester);
        final students = FakeStudentsAccess();
        await tester.pumpWidget(
          app(
            StudentFormPage(
              students: students,
              groups: FakeGroupsAccess([
                GroupEntry(GroupRow.fromJson(groupJson(_id)), pending: false),
              ]),
              profile: FakeProfileAccess(
                profileJson(
                  reasons: const [
                    {'key': 'orphan', 'label': 'يتيم'},
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('عليه 125 ج.م عن نص ديسمبر.'), findsOneWidget);
        await tester.enterText(field('name'), 'أحمد');
        await tester.tap(find.byKey(const Key('saveAndNext')));
        await tester.pumpAndSettle();
        expect(students.created.single.joinDate, isNull);

        await tester.tap(find.byKey(const Key('start:next')));
        await tester.pumpAndSettle();
        await tester.enterText(field('name'), 'منى');
        await tester.tap(find.byKey(const Key('saveAndNext')));
        await tester.pumpAndSettle();
        // The next one starts like the one before.
        await tester.enterText(field('name'), 'سارة');
        await tester.tap(find.byKey(const Key('saveAndNext')));
        await tester.pumpAndSettle();
        expect(
          [for (final s in students.created.skip(1)) s.joinDate],
          ['2027-01-01', '2027-01-01'],
        );

        await tester.tap(find.byKey(const Key('group:none')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('startNote')), findsNothing);
      },
    );

    testWidgets('the only group is chosen already', (tester) async {
      tallScreen(tester);
      const g1 = '00000000-0000-4000-8000-000000000001';
      final students = FakeStudentsAccess();
      await tester.pumpWidget(
        app(
          StudentFormPage(
            students: students,
            groups: FakeGroupsAccess([
              GroupEntry(GroupRow.fromJson(groupJson(g1)), pending: false),
            ]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(field('name'), 'أحمد');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(students.created.single.groupId, g1);
    });

    testWidgets('without edit_students the form is empty (fails closed)', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(
        app(
          StudentFormPage(
            students: FakeStudentsAccess(),
            groups: FakeGroupsAccess(),
          ),
          role: 'assistant',
          perms: const ['view_students'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save')), findsNothing);
    });
  });

  group('edit form', () {
    testWidgets('sends only the changed fields; clearing a phone sends null', (
      tester,
    ) async {
      tallScreen(tester);
      final students = FakeStudentsAccess([studentEntry(_id)]);
      await tester.pumpWidget(
        app(
          StudentFormPage(
            students: students,
            groups: FakeGroupsAccess(),
            studentId: _id,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(students.patches, isEmpty);
      await tester.enterText(field('name'), 'اسم جديد');
      await tester.enterText(field('parentPhone'), '+201112345678');
      await tester.tap(find.byKey(const Key('status:inactive')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(students.patches.single.$1, _id);
      expect(students.patches.single.$2, {
        'name': 'اسم جديد',
        'parentPhone': '01112345678',
        'status': 'inactive',
      });
    });
  });

  group('list', () {
    testWidgets(
      'search احمد finds أحمد; pending pill; add needs edit_students',
      (tester) async {
        final students = FakeStudentsAccess([
          studentEntry(_id, pending: true),
          studentEntry(_id2, name: 'منى'),
        ]);
        await tester.pumpWidget(
          app(StudentsListPage(students: students, groups: FakeGroupsAccess())),
        );
        await tester.pumpAndSettle();
        expect(find.text('أحمد علي'), findsOneWidget);
        expect(find.text('منى'), findsOneWidget);
        expect(find.text('لسه بيتزامن'), findsOneWidget);
        expect(find.byKey(const Key('addStudent')), findsOneWidget);
        await tester.enterText(find.byKey(const Key('search')), 'احمد');
        await tester.pumpAndSettle();
        expect(find.text('أحمد علي'), findsOneWidget);
        expect(find.text('منى'), findsNothing);

        await tester.pumpWidget(
          app(
            StudentsListPage(students: students, groups: FakeGroupsAccess()),
            role: 'assistant',
            perms: const ['view_students'],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('addStudent')), findsNothing);
      },
    );

    testWidgets('a student created past the plan limit carries the flag', (
      tester,
    ) async {
      final flagged = StudentEntry(
        StudentRow.fromJson({
          ...studentJson(_id),
          'overLimitAt': '2026-12-03T08:00:00.000Z',
        }),
        pending: false,
      );
      final students = FakeStudentsAccess([
        flagged,
        studentEntry(_id2, name: 'منى'),
      ]);
      await tester.pumpWidget(
        app(StudentsListPage(students: students, groups: FakeGroupsAccess())),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overLimit:$_id')), findsOneWidget);
      expect(find.text('اتضاف بعد ما الباقة اتملت'), findsOneWidget);
      expect(find.byKey(const Key('overLimit:$_id2')), findsNothing);
    });

    testWidgets('without view_students nothing is listed', (tester) async {
      final students = FakeStudentsAccess([studentEntry(_id)]);
      await tester.pumpWidget(
        app(
          StudentsListPage(students: students, groups: FakeGroupsAccess()),
          role: 'cashier',
          perms: const ['collect_payments'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('أحمد علي'), findsNothing);
      expect(find.text('معندكش صلاحية تشوف الطلاب.'), findsOneWidget);
    });
  });

  group('tab host', () {
    test(
      'the registry holds the profile, attendance, homework, money, exams and family tabs, each with a permission',
      () {
        expect(
          [for (final t in kStudentTabs) t.id],
          [
            'profile',
            'attendance',
            'homework',
            'money',
            'exams',
            'family_access',
          ],
        );
        expect(
          [for (final t in kStudentTabs) t.permission],
          [
            'view_students',
            'view_attendance',
            'view_homework',
            'view_invoices',
            'view_results',
            'manage_access_codes',
          ],
        );
      },
    );

    testWidgets('tabs are filtered by permission', (tester) async {
      final students = FakeStudentsAccess([studentEntry(_id)]);
      Widget page(String role, List<String> perms) => app(
        StudentDetailPage(
          students: students,
          studentId: _id,
          tabs: kStudentTabs,
          accessCodes: FakeAccessCodes(),
          profile: FakeProfileAccess(profileJson()),
        ),
        role: role,
        perms: perms,
      );
      await tester.pumpWidget(page('assistant', ['view_students']));
      await tester.pumpAndSettle();
      expect(find.text('كود البطاقة'), findsOneWidget);
      expect(find.text('العائلة'), findsNothing);
      await tester.pumpWidget(page('owner', const []));
      await tester.pumpAndSettle();
      expect(find.text('العائلة'), findsOneWidget);
    });

    testWidgets('the numbers call, and say so when no call can be made', (
      tester,
    ) async {
      final opened = <Uri>[];
      var works = true;
      await tester.pumpWidget(
        app(
          StudentDetailPage(
            students: FakeStudentsAccess([
              studentEntry(_id, parentPhone: '01012345678'),
            ]),
            studentId: _id,
            tabs: kStudentTabs,
            launch: (uri) async {
              opened.add(uri);
              return works;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The student has no number of his own.
      expect(find.byKey(const Key('call:student')), findsNothing);
      await tester.tap(find.byKey(const Key('call:parent')));
      await tester.pumpAndSettle();
      expect(opened.single, Uri(scheme: 'tel', path: '01012345678'));
      expect(find.byType(SnackBar), findsNothing);
      works = false;
      await tester.tap(find.byKey(const Key('call:parent')));
      await tester.pumpAndSettle();
      expect(find.text('المكالمة مافتحتش. الرقم 01012345678'), findsOneWidget);
    });

    testWidgets('a tab with an unknown permission never shows', (tester) async {
      final students = FakeStudentsAccess([studentEntry(_id)]);
      await tester.pumpWidget(
        app(
          StudentDetailPage(
            students: students,
            studentId: _id,
            tabs: [
              StudentTab(
                id: 'x',
                title: 'سري',
                permission: 'no_such_permission',
                builder: (c, ctx) => const Text('secret'),
              ),
            ],
          ),
          role: 'assistant',
          perms: const ['view_students'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('سري'), findsNothing);
      expect(find.text('secret'), findsNothing);
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeStudentsAccess students;

    Future<void> pump(WidgetTester tester, AuthReady s) async {
      tallScreen(tester);
      auth = FakeAuthCubit(s);
      router = buildRouter(auth: auth);
      students = FakeStudentsAccess([
        studentEntry(_id),
        studentEntry(_id2, name: 'منى'),
      ]);
      final sync = FakeSyncAccess()
        ..students = students
        ..groups = FakeGroupsAccess()
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(
          router: router,
          auth: auth,
          sync: sync,
          accessCodes: FakeAccessCodes(),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/students');
      await tester.pumpAndSettle();
    }

    String location() =>
        router.routerDelegate.currentConfiguration.uri.toString();

    testWidgets('open, delete via the confirm dialog, land back on the list', (
      tester,
    ) async {
      await pump(tester, readyAs('owner'));
      await tester.tap(find.text('أحمد علي'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleteStudent')));
      await tester.pumpAndSettle();
      expect(find.text('تحذف أحمد علي؟'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmDelete')));
      await tester.pumpAndSettle();
      expect(students.deleted, [_id]);
      expect(students.erased, isEmpty);
      expect(find.byKey(const Key('deleteStudent')), findsNothing);
      expect(find.text('منى'), findsOneWidget);
      expect(find.text('أحمد علي'), findsNothing);
    });

    testWidgets('from his data: his brother, and his own card to print', (
      tester,
    ) async {
      await pump(tester, readyAs('owner'));
      students.entries = [
        studentEntry(_id, familyId: 'fam'),
        studentEntry(_id2, name: 'منى', familyId: 'fam'),
      ];
      await tester.tap(find.text('أحمد علي'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('siblingRow:$_id2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('siblingRow:$_id')), findsOneWidget);
      await tester.tap(find.byKey(const Key('printCard')));
      await tester.pumpAndSettle();
      expect(find.byType(PrintCardsPage), findsOneWidget);
      expect(find.text('هتطبع لمين؟ (1 من 2)'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CardPreview),
          matching: find.text('منى'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the owner may have him forgotten too, and only the owner', (
      tester,
    ) async {
      await pump(tester, readyAs('owner'));
      await tester.tap(find.text('أحمد علي'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleteStudent')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('eraseToo')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('احذف وامسح'));
      await tester.pumpAndSettle();
      expect(students.erased, [_id]);
      expect(students.deleted, isEmpty);
      expect(find.text('أحمد علي'), findsNothing);
    });

    testWidgets('an assistant who deletes is not offered the erasing', (
      tester,
    ) async {
      await pump(
        tester,
        readyAs('supervisor', ['view_students', 'delete_students']),
      );
      await tester.tap(find.text('أحمد علي'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleteStudent')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmDelete')), findsOneWidget);
      expect(find.byKey(const Key('eraseToo')), findsNothing);
    });

    testWidgets('cancelling the delete dialog keeps the student', (
      tester,
    ) async {
      await pump(tester, readyAs('owner'));
      await tester.tap(find.text('أحمد علي'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleteStudent')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(students.deleted, isEmpty);
      expect(find.byKey(const Key('deleteStudent')), findsOneWidget);
    });

    testWidgets('link a sibling through the picker dialog', (tester) async {
      await pump(tester, readyAs('owner'));
      await tester.tap(find.text('أحمد علي'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('linkSibling')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sibling:$_id')), findsNothing);
      await tester.tap(find.byKey(const Key('sibling:$_id2')));
      await tester.pumpAndSettle();
      expect(students.links, [(_id, _id2)]);
      expect(find.byKey(const Key('linkSibling')), findsOneWidget);
      expect(find.byKey(const Key('siblingSearch')), findsNothing);
    });

    testWidgets('a viewer is redirected away from the form routes', (
      tester,
    ) async {
      await pump(tester, readyAs('assistant', ['view_students']));
      router.go('/students/new');
      await tester.pumpAndSettle();
      expect(location(), '/students');
      router.go('/students/$_id/edit');
      await tester.pumpAndSettle();
      expect(location(), '/students');
      router.go('/students/$_id');
      await tester.pumpAndSettle();
      expect(location(), '/students/$_id');
    });

    testWidgets('print-cards needs view_students', (tester) async {
      await pump(tester, readyAs('assistant', ['view_groups']));
      router.go('/students/print-cards');
      await tester.pumpAndSettle();
      expect(location(), '/students');
    });

    testWidgets('print-cards opens with view_students', (tester) async {
      await pump(tester, readyAs('assistant', ['view_students']));
      router.go('/students/print-cards');
      await tester.pumpAndSettle();
      expect(location(), '/students/print-cards');
    });
  });
}
