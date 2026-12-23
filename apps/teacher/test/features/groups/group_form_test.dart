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

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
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

void main() {
  group('create form', () {
    testWidgets('defaults the subject to the first profile subject and saves', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess();
      final profile = FakeProfileAccess(
        profileJson(subjects: const ['physics', 'math']),
      );
      await tester.pumpWidget(
        app(GroupFormPage(groups: groups, profile: profile)),
      );
      await tester.pumpAndSettle();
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
        'physics',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('name')),
          matching: find.byType(TextField),
        ),
        'مجموعة السبت',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('pricePerMonth')),
          matching: find.byType(TextField),
        ),
        '٢٥٠',
      );
      await tester.tap(find.text('الصف الثالث الثانوي'));
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final d = groups.created.single;
      expect(d.name, 'مجموعة السبت');
      expect(d.subject, 'physics');
      expect(d.stage, 'secondary');
      expect(d.gradeYear, '3rd_secondary');
      expect(d.pricePerMonth, const Money(25000));
      expect(d.color, kGroupPalette.first, reason: 'no choice made');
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
        expect(find.text('اختر الصف'), findsOneWidget);
        expect(groups.created, isEmpty);
      },
    );

    testWidgets('schedule slots are validated, added and removed', (
      tester,
    ) async {
      tallScreen(tester);
      final groups = FakeGroupsAccess();
      await tester.pumpWidget(app(GroupFormPage(groups: groups)));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('slotTime')),
          matching: find.byType(TextField),
        ),
        '25:00',
      );
      await tester.tap(find.byKey(const Key('addSlot')));
      await tester.pump();
      expect(find.text('اكتب الوقت بصيغة 17:00'), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('slotTime')),
          matching: find.byType(TextField),
        ),
        '5:30',
      );
      await tester.tap(find.byKey(const Key('addSlot')));
      await tester.pump();
      expect(find.textContaining('05:30'), findsOneWidget);
      await tester.tap(find.byKey(const Key('removeSlot0')));
      await tester.pump();
      expect(find.textContaining('05:30'), findsNothing);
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
      await tester.tap(find.byKey(const Key('isOnline')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(groups.patches.single.$1, _id);
      expect(groups.patches.single.$2, {'name': 'اسم جديد', 'isOnline': true});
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
      expect(find.text('قيد المزامنة'), findsOneWidget);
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
      expect(find.text('ليس لديك صلاحية عرض المجموعات.'), findsOneWidget);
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
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
      router.go('/groups');
      await tester.pumpAndSettle();
    }

    String location() =>
        router.routerDelegate.currentConfiguration.uri.toString();

    testWidgets('open, delete via the confirm dialog, land back on the list', (
      tester,
    ) async {
      await pump(tester, readyAs('owner'));
      expect(find.text('ثالثة ثانوي'), findsOneWidget);
      await tester.tap(find.text('ثالثة ثانوي'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deleteGroup')), findsOneWidget);
      await tester.tap(find.byKey(const Key('deleteGroup')));
      await tester.pumpAndSettle();
      expect(find.text('حذف المجموعة؟'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmDelete')));
      await tester.pumpAndSettle();
      expect(groups.deleted, [_id]);
      expect(find.byKey(const Key('deleteGroup')), findsNothing);
      expect(find.text('لا توجد مجموعات بعد'), findsOneWidget);
    });

    testWidgets('cancelling the dialog keeps the group', (tester) async {
      await pump(tester, readyAs('owner'));
      await tester.tap(find.text('ثالثة ثانوي'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleteGroup')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(groups.deleted, isEmpty);
      expect(find.byKey(const Key('deleteGroup')), findsOneWidget);
    });

    testWidgets(
      'a viewer is redirected away from /groups/new and /groups/<id>',
      (tester) async {
        await pump(tester, readyAs('assistant', ['view_groups']));
        router.go('/groups/new');
        await tester.pumpAndSettle();
        expect(location(), '/groups');
        router.go('/groups/$_id');
        await tester.pumpAndSettle();
        expect(location(), '/groups');
      },
    );
  });
}
