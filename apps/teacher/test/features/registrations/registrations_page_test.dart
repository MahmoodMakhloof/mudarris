import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/registrations_repository.dart';
import 'package:mudarris_teacher/features/registrations/registrations_page.dart';
import 'package:mudarris_teacher/features/registrations/registrations_routes.dart';
import 'package:mudarris_teacher/features/shell/more_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_registrations.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/fake_templates.dart';
import '../../support/pump_app.dart';

const _r1 = '00000000-0000-4000-8000-0000000000c1';
const _r2 = '00000000-0000-4000-8000-0000000000c2';
const _r3 = '00000000-0000-4000-8000-0000000000c3';
const _g1 = '00000000-0000-4000-8000-000000000001';

FakeRegistrationsAccess three() => FakeRegistrationsAccess([
  registrationRow(
    _r1,
    name: 'منى سعيد',
    submittedAt: '2026-12-01T10:00:00.000Z',
  ),
  registrationRow(
    _r2,
    name: 'علي حسن',
    parentPhone: '01255556666',
    areaName: 'الهرم',
    submittedAt: '2026-12-02T10:00:00.000Z',
  ),
  registrationRow(_r3, name: 'سارة', submittedAt: '2026-12-03T10:00:00.000Z'),
]);

void main() {
  test('submittedAtLabel uses the tenant timezone, not the device zone', () {
    // 10:00Z is 12:00 in Cairo (winter, UTC+2), whatever the machine's zone.
    expect(
      submittedAtLabel('2026-12-01T10:00:00.000Z'),
      'الثلاثاء 1 ديسمبر، 12:00 م',
    );
    expect(
      submittedAtLabel('2026-12-01T10:00:00.000Z', timezone: 'Asia/Riyadh'),
      'الثلاثاء 1 ديسمبر، 1:00 م',
    );
    expect(submittedAtLabel('nope'), '');
  });

  group('RegistrationsPage', () {
    late FakeRegistrationsAccess regs;
    final opened = <String>[];

    Future<void> pump(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
      FakeRegistrationsAccess? access,
    }) async {
      tallScreen(tester);
      regs = access ?? three();
      opened.clear();
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          RegistrationsPage(registrations: regs, onConvert: opened.add),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists newest first with grade, area and phones', (
      tester,
    ) async {
      await pump(tester);
      final order = [
        for (final id in [_r3, _r2, _r1])
          tester.getTopLeft(find.byKey(Key('reg:$id'))).dy,
      ];
      expect(order, [...order]..sort());
      expect(find.textContaining('تانية ثانوي'), findsWidgets);
      expect(find.textContaining('الهرم'), findsOneWidget);
      expect(find.textContaining('01255556666'), findsOneWidget);
    });

    testWidgets('search by name, Arabic-digit phone and area', (tester) async {
      await pump(tester);
      await tester.enterText(find.byKey(const Key('search')), 'علي');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reg:$_r2')), findsOneWidget);
      expect(find.byKey(const Key('reg:$_r1')), findsNothing);
      await tester.enterText(find.byKey(const Key('search')), '٠١٢٥٥٥٥٦٦٦٦');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reg:$_r2')), findsOneWidget);
      expect(find.byKey(const Key('reg:$_r3')), findsNothing);
      await tester.enterText(find.byKey(const Key('search')), 'الهرم');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reg:$_r2')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('search')), 'مفيش');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('noMatches')), findsOneWidget);
    });

    testWidgets('an empty inbox says so', (tester) async {
      await pump(tester, access: FakeRegistrationsAccess());
      expect(find.byKey(const Key('noRegistrations')), findsOneWidget);
    });

    testWidgets('convert opens the form for that registration', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('convert:$_r2')));
      await tester.pumpAndSettle();
      expect(opened, [_r2]);
    });

    testWidgets('reject asks first; no sends nothing, yes dismisses', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('reject:$_r2')));
      await tester.pumpAndSettle();
      expect(find.textContaining('علي حسن'), findsWidgets);
      await tester.tap(find.byKey(const Key('confirmNo')));
      await tester.pumpAndSettle();
      expect(regs.dismissed, isEmpty);
      await tester.tap(find.byKey(const Key('reject:$_r2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(regs.dismissed, [_r2]);
      expect(find.byKey(const Key('reg:$_r2')), findsNothing);
    });

    testWidgets('bulk reject: select, select all, confirm', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reg:$_r1')));
      await tester.tap(find.byKey(const Key('reg:$_r3')));
      await tester.pumpAndSettle();
      expect(find.text('اخترت 2'), findsOneWidget);
      await tester.tap(find.byKey(const Key('deleteSelected')));
      await tester.pumpAndSettle();
      expect(find.textContaining('2'), findsWidgets);
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(regs.dismissed.toSet(), {_r1, _r3});
      expect(find.byKey(const Key('reg:$_r2')), findsOneWidget);
    });

    testWidgets('a viewer (view_students only) sees the list, no actions', (
      tester,
    ) async {
      await pump(tester, role: 'staff', perms: ['view_students']);
      expect(find.byKey(const Key('reg:$_r1')), findsOneWidget);
      expect(find.byKey(const Key('convert:$_r1')), findsNothing);
      expect(find.byKey(const Key('reject:$_r1')), findsNothing);
      expect(find.byKey(const Key('selectMode')), findsNothing);
    });

    testWidgets('without view_students nothing is shown (fails closed)', (
      tester,
    ) async {
      await pump(tester, role: 'staff', perms: ['view_groups']);
      expect(find.byKey(const Key('reg:$_r1')), findsNothing);
      expect(find.text('مش متاح ليك'), findsOneWidget);
    });
  });

  group('answering a request', () {
    late FakeTemplatesAccess templates;
    late List<Uri> opened;
    const g2 = '00000000-0000-4000-8000-000000000002';

    Future<void> pump(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      opened = [];
      final sync = FakeSyncAccess()
        ..templates = templates
        ..profile = FakeProfileAccess(
          profileJson(
            reasons: const [
              {'key': 'orphan', 'label': 'يتيم'},
            ],
          ),
        )
        ..groups = FakeGroupsAccess([
          GroupEntry(
            GroupRow.fromJson(groupJson(_g1, name: 'السبت', maxStudents: 1)),
            pending: false,
          ),
          GroupEntry(
            GroupRow.fromJson(groupJson(g2, name: 'الأحد')),
            pending: false,
          ),
        ])
        ..students = FakeStudentsAccess([
          studentEntry('00000000-0000-4000-8000-0000000000a1', groupId: _g1),
        ]);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          AppServices(
            sync: sync,
            recovery: null,
            child: RegistrationsPage(
              registrations: FakeRegistrationsAccess([
                registrationRow(_r1, groupId: _g1, exemptionReason: 'orphan'),
                registrationRow(_r2, name: 'علي حسن', groupId: _r3),
              ]),
              onConvert: (_) {},
              profile: sync.profile,
              groups: sync.groups,
              students: sync.students,
              templates: templates,
              launch: (u) async {
                opened.add(u);
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    setUp(() => templates = FakeTemplatesAccess());

    testWidgets(
      'the group asked for shows with its times, and when it is full',
      (tester) async {
        await pump(tester);
        expect(find.text('عايز السبت'), findsOneWidget);
        expect(find.text('السبت 5:00 م'), findsOneWidget);
        expect(find.text('مكتملة'), findsOneWidget);
        expect(find.text('طلب إعفاء: يتيم'), findsOneWidget);
        // A group that is not there any more is not mentioned.
        expect(find.textContaining('عايز'), findsOneWidget);
      },
    );

    testWidgets('the message is written for him, and the card remembers it', (
      tester,
    ) async {
      await pump(tester);
      expect(find.byKey(const Key('written:$_r1')), findsNothing);
      await tester.tap(find.byKey(const Key('message:$_r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sendWhatsapp')));
      await tester.pumpAndSettle();
      final text = opened.single.queryParameters['text']!;
      expect(opened.single.path, '/201112345678');
      expect(text, contains('وصلنا طلب تسجيل منى سعيد.'));
      expect(text, contains('المجموعة: السبت\nالميعاد: السبت 5:00 م\n'));
      expect(find.byKey(const Key('written:$_r1')), findsOneWidget);
      // It is still marked the next time the page opens.
      await tester.pumpWidget(const SizedBox());
      await pump(tester);
      expect(find.byKey(const Key('written:$_r1')), findsOneWidget);
      expect(find.byKey(const Key('written:$_r2')), findsNothing);
    });

    testWidgets('without a group the message says nothing about one', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('message:$_r2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sendWhatsapp')));
      await tester.pumpAndSettle();
      final text = opened.single.queryParameters['text']!;
      expect(text, isNot(contains('المجموعة')));
      expect(text, contains('محتاجين نأكد مع حضرتك الميعاد وأول حصة.'));
    });

    testWidgets(
      'a call goes to the parent; no message without the permission',
      (tester) async {
        await pump(tester, role: 'staff', perms: ['view_students']);
        expect(find.byKey(const Key('message:$_r1')), findsNothing);
        await tester.tap(find.byKey(const Key('call:$_r1')));
        await tester.pumpAndSettle();
        expect(opened, [Uri(scheme: 'tel', path: '01112345678')]);
      },
    );
  });

  test(
    'a request starts in the group asked for, or in the only one of its grade',
    () {
      GroupEntry g(
        String id, {
        String grade = '2nd_secondary',
        String? status,
      }) => GroupEntry(
        GroupRow.fromJson({
          ...groupJson(id),
          'gradeYear': grade,
          'status': status ?? 'active',
        }),
        pending: false,
      );
      final wish = registrationRow(_r1, groupId: _g1);
      final any = registrationRow(_r1);
      expect(groupForRegistration(wish, [g(_g1), g(_r2)]), _g1);
      expect(
        groupForRegistration(wish, [g(_g1, status: 'archived'), g(_r2)]),
        _r2,
      );
      expect(groupForRegistration(any, [g(_g1), g(_r2)]), isNull);
      expect(
        groupForRegistration(any, [g(_g1), g(_r2, grade: '3rd_secondary')]),
        _g1,
      );
      expect(groupForRegistration(any, const []), isNull);
    },
  );

  group('routes: /more/registrations and its nested pages', () {
    final owner = readyAs('owner');
    final viewer = readyAs('staff', ['view_students']);
    final editor = readyAs('staff', ['view_students', 'edit_students']);
    final none = readyAs('staff', ['view_groups']);

    test('the section is listed under المزيد with view_students', () {
      final e = kMoreEntries.singleWhere((e) => e.route == kRegistrationsRoute);
      expect(e.perm, 'view_students');
    });

    test('the section needs view_students', () {
      expect(authRedirect(none, kRegistrationsRoute), '/more');
      expect(authRedirect(viewer, kRegistrationsRoute), isNull);
    });

    test(
      'the convert page matches by section prefix and needs edit_students',
      () {
        final loc = registrationConvertRoute(_r1);
        expect(authRedirect(owner, loc), isNull);
        expect(authRedirect(editor, loc), isNull);
        expect(authRedirect(viewer, loc), kRegistrationsRoute);
        expect(authRedirect(none, loc), '/more');
      },
    );

    test('an unknown page nested in the section goes to the section', () {
      expect(
        authRedirect(editor, '$kRegistrationsRoute/nonsense'),
        kRegistrationsRoute,
      );
      expect(
        authRedirect(editor, '$kRegistrationsRoute/$_r1/other'),
        kRegistrationsRoute,
      );
      expect(authRedirect(editor, '/more/registrationsX'), '/more');
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeRegistrationsAccess regs;
    late FakeStudentsAccess students;

    Future<void> pump(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
      List<Map<String, String>> reasons = const [],
      FakeRegistrationsAccess? access,
    }) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs(role, perms));
      router = buildRouter(auth: auth);
      regs = access ?? three();
      students = FakeStudentsAccess();
      final sync = FakeSyncAccess()
        ..registrations = regs
        ..students = students
        ..groups = FakeGroupsAccess([
          GroupEntry(GroupRow.fromJson(groupJson(_g1)), pending: false),
        ])
        ..profile = FakeProfileAccess(profileJson(reasons: reasons));
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
      router.go(kRegistrationsRoute);
      await tester.pumpAndSettle();
    }

    String location() =>
        router.routerDelegate.currentConfiguration.uri.toString();

    testWidgets('the reject confirm closes on its own context', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('reject:$_r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmNo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmYes')), findsNothing);
      expect(location(), kRegistrationsRoute);
      await tester.tap(find.byKey(const Key('reject:$_r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(regs.dismissed, [_r1]);
      expect(location(), kRegistrationsRoute);
    });

    testWidgets('the bulk confirm closes on its own context', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reg:$_r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleteSelected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmYes')), findsNothing);
      expect(regs.dismissed, [_r1]);
      expect(location(), kRegistrationsRoute);
    });

    testWidgets(
      'convert: the form is prefilled, the teacher picks the group, one convert is queued',
      (tester) async {
        await pump(tester);
        await tester.tap(find.byKey(const Key('convert:$_r1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('name')), findsOneWidget);
        expect(
          tester
              .widget<TextField>(
                find.descendant(
                  of: find.byKey(const Key('name')),
                  matching: find.byType(TextField),
                ),
              )
              .controller!
              .text,
          'منى سعيد',
        );
        expect(
          tester
              .widget<TextField>(
                find.descendant(
                  of: find.byKey(const Key('phone')),
                  matching: find.byType(TextField),
                ),
              )
              .controller!
              .text,
          '01012345678',
        );
        expect(
          tester
              .widget<TextField>(
                find.descendant(
                  of: find.byKey(const Key('parentPhone')),
                  matching: find.byType(TextField),
                ),
              )
              .controller!
              .text,
          '01112345678',
        );
        await tester.tap(find.byKey(const Key('group:$_g1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        expect(students.created, isEmpty, reason: 'not a plain student.create');
        final (id, draft) = regs.converted.single;
        expect(id, _r1);
        expect(draft.name, 'منى سعيد');
        expect(draft.groupId, _g1);
        expect(draft.parentPhone, '01112345678');
        expect(location(), kRegistrationsRoute);
        expect(find.byKey(const Key('reg:$_r1')), findsNothing);
      },
    );

    testWidgets('a registration that asked for an exemption starts as free', (
      tester,
    ) async {
      await pump(
        tester,
        reasons: const [
          {'key': 'orphan', 'label': 'يتيم'},
        ],
        access: FakeRegistrationsAccess([
          registrationRow(_r1, exemptionReason: 'orphan'),
        ]),
      );
      await tester.tap(find.byKey(const Key('convert:$_r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final draft = regs.converted.single.$2;
      expect(draft.discountType, 'free');
      expect(draft.exemptionReason, 'orphan');
    });

    testWidgets('a registration gone from the phone shows a message', (
      tester,
    ) async {
      await pump(tester);
      router.go(
        registrationConvertRoute('00000000-0000-4000-8000-0000000000ee'),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('registrationMissing')), findsOneWidget);
    });

    testWidgets('a viewer is sent back from the convert page', (tester) async {
      await pump(tester, role: 'staff', perms: ['view_students']);
      router.go(registrationConvertRoute(_r1));
      await tester.pumpAndSettle();
      expect(location(), kRegistrationsRoute);
    });
  });
}
