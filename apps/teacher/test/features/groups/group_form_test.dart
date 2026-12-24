import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/groups/group_form_page.dart';
import 'package:mudarris_teacher/features/groups/groups_list_page.dart';
import 'package:mudarris_teacher/features/students/student_form_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _id = '00000000-0000-4000-8000-000000000001';

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

GroupEntry entry({bool pending = false}) =>
    GroupEntry(GroupRow.fromJson(groupJson(_id)), pending: pending);

Finder textField(String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));

String fieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(textField(key)).controller!.text;

void main() {
  group('create form', () {
    testWidgets('tapping makes a group: grade, days, hour and price', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess();
      final added = <String>[];
      final profile = FakeProfileAccess(
        profileJson(subjects: const ['physics', 'math']),
      );
      await tester.pumpWidget(
        app(
          GroupFormPage(
            groups: groups,
            profile: profile,
            onAddStudents: added.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Two subjects are offered, the first chosen.
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('subject:physics')))
            .selected,
        isTrue,
      );
      if (find.byKey(const Key('allGrades')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('allGrades')));
        await tester.pump();
      }
      await tester.tap(find.byKey(const Key('grade:3rd_secondary')));
      await tester.pump();
      expect(fieldText(tester, 'name'), 'تالتة ثانوي');
      // The first day asks for the hour; the next one takes the same.
      await tester.tap(find.byKey(const Key('slotDay:tuesday')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MdButton>(find.byKey(const Key('saveSlot'))).onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const Key('hour:5')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('length:90')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveSlot')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('slotDay:saturday')));
      await tester.pumpAndSettle();
      expect(fieldText(tester, 'name'), 'تالتة ثانوي، السبت والثلاثاء');
      await tester.enterText(textField('pricePerMonth'), '٢٥٠');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final d = groups.created.single;
      expect(d.name, 'تالتة ثانوي، السبت والثلاثاء');
      expect(d.subject, 'physics');
      expect(d.stage, 'secondary');
      expect(d.gradeYear, '3rd_secondary');
      expect(d.pricePerMonth, const Money(25000));
      expect(d.color, kGroupPalette.first, reason: 'no choice made');
      expect(
        [for (final i in d.schedule!) (i.day, i.time, i.durationMinutes)],
        [('saturday', '17:00', 90), ('tuesday', '17:00', 90)],
      );
      // What comes next is offered.
      await tester.tap(find.text('ضيف طلابها'));
      expect(added, hasLength(1));
    });

    testWidgets('a typed name stays when the days change', (tester) async {
      tallScreen(tester);
      await tester.pumpWidget(app(GroupFormPage(groups: FakeGroupsAccess())));
      await tester.pumpAndSettle();
      await tester.enterText(textField('name'), 'مجموعة السبت');
      await tester.tap(find.byKey(const Key('grade:3rd_secondary')));
      await tester.pump();
      expect(fieldText(tester, 'name'), 'مجموعة السبت');
    });

    testWidgets('only the price of the chosen way is asked first', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(app(GroupFormPage(groups: FakeGroupsAccess())));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pricePerMonth')), findsOneWidget);
      expect(find.byKey(const Key('pricePerSession')), findsNothing);
      await tester.tap(find.byKey(const Key('billing:per_session')));
      await tester.pump();
      expect(find.byKey(const Key('pricePerMonth')), findsNothing);
      expect(find.byKey(const Key('pricePerSession')), findsOneWidget);
    });

    testWidgets('by the class, eight at once: the price is for the eight', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess();
      await tester.pumpWidget(
        app(
          GroupFormPage(
            groups: groups,
            profile: FakeProfileAccess(profileJson()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(textField('name'), 'أ');
      await tester.tap(find.byKey(const Key('billing:per_session')));
      await tester.pump();
      await tester.enterText(textField('pricePerSession'), '50');
      await tester.pump();
      // The same price, said for eight.
      await tester.tap(find.byKey(const Key('together:8')));
      await tester.pump();
      expect(fieldText(tester, 'pricePerSession'), '400');
      expect(find.text('سعر الـ 8 حصص (ج.م)'), findsOneWidget);
      expect(find.textContaining('الحصة بـ 50 ج.م.'), findsOneWidget);
      await tester.enterText(textField('pricePerSession'), '٣٤٥');
      await tester.tap(find.byKey(const Key('chargeAbsence')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final d = groups.created.single;
      expect(d.billingMode, 'per_session');
      // Eight of them never come to more than what he asks for.
      expect(d.pricePerSession, const Money(4312));
      expect((d.sessionsPerPayment, d.chargeAbsence), (8, true));
    });

    testWidgets('a monthly group asks for nothing by the class', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess();
      await tester.pumpWidget(
        app(
          GroupFormPage(
            groups: groups,
            profile: FakeProfileAccess(profileJson()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(textField('name'), 'أ');
      // He looked at the other way and came back.
      await tester.tap(find.byKey(const Key('billing:per_session')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('together:8')));
      await tester.tap(find.byKey(const Key('chargeAbsence')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('billing:monthly')));
      await tester.pump();
      expect(find.byKey(const Key('together:8')), findsNothing);
      await tester.enterText(textField('pricePerMonth'), '250');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final d = groups.created.single;
      expect(d.pricePerMonth, const Money(25000));
      expect((d.sessionsPerPayment, d.chargeAbsence), (1, false));
    });

    test('a new group takes the first colour no other group has', () {
      GroupRow g(String id, String? color) =>
          GroupRow.fromJson(groupJson(id, color: color!));
      expect(nextGroupColor(const []), kGroupPalette[0]);
      expect(
        nextGroupColor([g('a', kGroupPalette[0]), g('b', kGroupPalette[1])]),
        kGroupPalette[2],
      );
      expect(kGroupPalette, isNot(contains(colorToHex(MdAccent.green.color))));
    });

    testWidgets('renders with an empty profile table (no default subject)', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess();
      await tester.pumpWidget(
        app(GroupFormPage(groups: groups, profile: FakeProfileAccess())),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const Key('subject')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        '',
      );
    });

    testWidgets(
      'a blank name and a missing grade are refused, nothing is sent',
      (tester) async {
        tallScreen(tester);
        final groups = FakeGroupsAccess();
        await tester.pumpWidget(app(GroupFormPage(groups: groups)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        expect(find.text('اكتب اسم المجموعة'), findsOneWidget);
        expect(find.text('اختار الصف'), findsOneWidget);
        expect(groups.created, isEmpty);
      },
    );

    testWidgets('a class is changed, repeated and removed from its sheet', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess([entry()]);
      await tester.pumpWidget(app(GroupFormPage(groups: groups, groupId: _id)));
      await tester.pumpAndSettle();
      expect(find.text('السبت 5:00 م'), findsOneWidget);
      Future<void> open(int n) async {
        await tester.tap(find.byKey(Key('slot:$n')));
        await tester.pumpAndSettle();
      }

      await open(0);
      await tester.tap(find.byKey(const Key('hour:10')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('am')));
      await tester.pump();
      expect(find.text('الصبح'), findsOneWidget);
      await tester.tap(find.byKey(const Key('saveSlot')));
      await tester.pumpAndSettle();
      expect(find.text('السبت 10:00 ص'), findsOneWidget);
      // A second class on the same day.
      await open(0);
      await tester.tap(find.byKey(const Key('repeatSlot')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pm')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('saveSlot')));
      await tester.pumpAndSettle();
      expect(find.text('السبت 10:00 م'), findsOneWidget);
      await open(0);
      await tester.tap(find.byKey(const Key('removeSlot')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final sent = groups.patches.single.$2['schedule'] as List<ScheduleItem>;
      expect([for (final i in sent) i.time], ['22:00']);
      // Tapping a day that is on takes its classes off.
      await tester.tap(find.byKey(const Key('slotDay:saturday')));
      await tester.pump();
      expect(find.byKey(const Key('slot:0')), findsNothing);
    });

    testWidgets('without edit_groups the form is empty (fails closed)', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess();
      await tester.pumpWidget(
        app(
          GroupFormPage(groups: groups),
          role: 'assistant',
          perms: const ['view_groups'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save')), findsNothing);
    });
  });

  group('edit form', () {
    testWidgets('sends only the changed fields', (tester) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess([entry()]);
      await tester.pumpWidget(app(GroupFormPage(groups: groups, groupId: _id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(groups.patches, isEmpty);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('name')),
          matching: find.byType(TextField),
        ),
        'اسم جديد',
      );
      await tester.tap(find.byKey(const Key('formMore')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('isOnline')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(groups.patches.single.$1, _id);
      expect(groups.patches.single.$2, {'name': 'اسم جديد', 'isOnline': true});
    });

    testWidgets('a lot that does not divide opens as it was said', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess([
        GroupEntry(
          GroupRow.fromJson({
            ...groupJson(_id),
            'billingMode': 'per_session',
            'pricePerSession': '43.12',
            'sessionsPerPayment': 8,
          }),
          pending: false,
        ),
      ]);
      await tester.pumpWidget(app(GroupFormPage(groups: groups, groupId: _id)));
      await tester.pumpAndSettle();
      expect(fieldText(tester, 'pricePerSession'), '345');
      // Nothing touched, nothing sent.
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(groups.patches, isEmpty);
      await tester.tap(find.byKey(const Key('together:4')));
      await tester.pump();
      expect(fieldText(tester, 'pricePerSession'), '172.48');
      await tester.enterText(textField('pricePerSession'), '180');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(groups.patches.single.$2, {
        'pricePerSession': const Money(4500),
        'sessionsPerPayment': 4,
      });
    });
  });

  group('list', () {
    testWidgets('shows groups with the pending pill; add needs edit_groups', (
      tester,
    ) async {
      final groups = FakeGroupsAccess([entry(pending: true)]);
      await tester.pumpWidget(app(GroupsListPage(groups: groups)));
      await tester.pumpAndSettle();
      expect(find.text('ثالثة ثانوي'), findsOneWidget);
      expect(find.text('لسه بيتزامن'), findsOneWidget);
      expect(find.byKey(const Key('addGroup')), findsOneWidget);

      await tester.pumpWidget(
        app(
          GroupsListPage(groups: groups),
          role: 'assistant',
          perms: const ['view_groups'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ثالثة ثانوي'), findsOneWidget);
      expect(find.byKey(const Key('addGroup')), findsNothing);
    });

    testWidgets('without view_groups the list is not built', (tester) async {
      final groups = FakeGroupsAccess([entry()]);
      await tester.pumpWidget(
        app(
          GroupsListPage(groups: groups),
          role: 'cashier',
          perms: const ['collect_payments'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ثالثة ثانوي'), findsNothing);
      expect(find.text('معندكش صلاحية تشوف المجموعات.'), findsOneWidget);
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeGroupsAccess groups;

    Future<void> pump(WidgetTester tester, AuthReady s) async {
      tallScreen(tester);
      auth = FakeAuthCubit(s);
      router = buildRouter(auth: auth);
      groups = FakeGroupsAccess([entry()]);
      final sync = FakeSyncAccess()
        ..groups = groups
        ..students = FakeStudentsAccess()
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
      router.go('/groups');
      await tester.pumpAndSettle();
    }

    String location() => router.state.uri.toString();

    Future<void> openForm(WidgetTester tester) async {
      await tester.tap(find.text('ثالثة ثانوي'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('editGroup')));
      await tester.pumpAndSettle();
    }

    testWidgets('open, delete via the confirm dialog, land back on the list', (
      tester,
    ) async {
      await pump(tester, readyAs('owner'));
      expect(find.text('ثالثة ثانوي'), findsOneWidget);
      await openForm(tester);
      expect(find.byKey(const Key('deleteGroup')), findsOneWidget);
      await tester.tap(find.byKey(const Key('deleteGroup')));
      await tester.pumpAndSettle();
      expect(find.text('حذف المجموعة؟'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmDelete')));
      await tester.pumpAndSettle();
      expect(groups.deleted, [_id]);
      expect(find.byKey(const Key('deleteGroup')), findsNothing);
      expect(location(), '/groups');
      expect(find.text('لسه مفيش مجموعات'), findsOneWidget);
    });

    // The form is closed when the button is pressed: its own context leads
    // nowhere any more.
    testWidgets('«أضف طلابها» opens the student form in the new group', (
      tester,
    ) async {
      await pump(tester, readyAs('owner'));
      router.push('/groups/new');
      await tester.pumpAndSettle();
      await tester.enterText(textField('name'), 'مجموعة جديدة');
      await tester.enterText(textField('pricePerMonth'), '300');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(groups.created, hasLength(1));
      expect(location(), '/groups');
      await tester.tap(find.text('ضيف طلابها'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(StudentFormPage), findsOneWidget);
      expect(
        tester.widget<StudentFormPage>(find.byType(StudentFormPage)).groupId,
        isNotNull,
      );
    });

    testWidgets('cancelling the dialog keeps the group', (tester) async {
      await pump(tester, readyAs('owner'));
      await openForm(tester);
      await tester.tap(find.byKey(const Key('deleteGroup')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(groups.deleted, isEmpty);
      expect(find.byKey(const Key('deleteGroup')), findsOneWidget);
    });

    testWidgets('a viewer sees the group but not its form', (tester) async {
      await pump(tester, readyAs('assistant', ['view_groups']));
      router.go('/groups/new');
      await tester.pumpAndSettle();
      expect(location(), '/groups');
      router.go('/groups/$_id/edit');
      await tester.pumpAndSettle();
      expect(location(), '/groups');
      router.go('/groups/$_id');
      await tester.pumpAndSettle();
      expect(find.text('السبت 5:00 م'), findsOneWidget);
      expect(find.byKey(const Key('editGroup')), findsNothing);
      for (final k in ['Attendance', 'Homework', 'Message', 'AddStudent']) {
        expect(find.byKey(Key('group$k')), findsNothing, reason: k);
      }
    });

    testWidgets('the group is one tap from its roll call', (tester) async {
      await pump(tester, readyAs('owner'));
      await tester.tap(find.text('ثالثة ثانوي'));
      await tester.pumpAndSettle();
      for (final k in ['Attendance', 'Homework', 'Message', 'AddStudent']) {
        expect(find.byKey(Key('group$k')), findsOneWidget, reason: k);
      }
      await tester.tap(find.byKey(const Key('groupAttendance')));
      await tester.pumpAndSettle();
      expect(location(), '/more/attendance?group=$_id');
    });
  });
}
