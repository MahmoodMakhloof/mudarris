import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/staff/initial_password_sheet.dart';
import 'package:mudarris_teacher/features/staff/staff_errors.dart';
import 'package:mudarris_teacher/features/staff/staff_form_page.dart';
import 'package:mudarris_teacher/features/staff/staff_list_page.dart';
import 'package:mudarris_teacher/features/staff/staff_presets.dart';
import 'package:mudarris_teacher/features/staff/staff_routes.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_staff.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const offlineText = 'محتاج إنترنت';

Finder field(String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));

Set<String> ticked(WidgetTester tester) => {
  for (final p in kAllPermissions)
    if (find.byKey(Key('perm:$p')).evaluate().isNotEmpty &&
        tester.widget<CheckboxListTile>(find.byKey(Key('perm:$p'))).value ==
            true)
      p,
};

Future<void> pumpForm(
  WidgetTester tester,
  FakeStaffAccess staff, {
  String role = 'owner',
  List<String> perms = const [],
  String? memberId,
  List<Uri>? launched,
}) async {
  tallScreen(tester);
  await tester.pumpWidget(
    wrapApp(
      FakeAuthCubit(readyAs(role, perms)),
      StaffFormPage(
        staff: staff,
        memberId: memberId,
        launch: (u) async {
          launched?.add(u);
          return true;
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The permissions are folded under the role.
Future<void> openPerms(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('formMore')));
  await tester.pumpAndSettle();
}

Future<void> fillNew(
  WidgetTester tester, {
  String phone = '',
  String email = 'Sara@Example.com',
}) async {
  await tester.enterText(field('email'), email);
  await tester.enterText(field('name'), 'سارة');
  if (phone.isNotEmpty) await tester.enterText(field('phone'), phone);
  await tester.pump();
}

void main() {
  group('router: /more/employees/* match by section prefix', () {
    final owner = readyAs('owner').claims;
    final manager = readyAs('supervisor', const ['manage_employees']).claims;
    final cashier = readyAs('cashier', const ['view_students']).claims;
    final st = AuthReady(manager, fakeUser, fakeTenant);
    final cs = AuthReady(cashier, fakeUser, fakeTenant);
    final ow = AuthReady(owner, fakeUser, fakeTenant);

    test(
      'a manage_employees holder reaches the list, the form and an edit',
      () {
        for (final loc in [
          kStaffRoute,
          kStaffNewRoute,
          staffEditRoute(staffUuid1),
        ]) {
          expect(authRedirect(st, loc), isNull, reason: loc);
          expect(authRedirect(ow, loc), isNull, reason: loc);
        }
      },
    );

    test('without manage_employees every one of them goes to /more', () {
      for (final loc in [
        kStaffRoute,
        kStaffNewRoute,
        staffEditRoute(staffUuid1),
      ]) {
        expect(authRedirect(cs, loc), '/more', reason: loc);
      }
    });

    test('an unknown page nested in the section goes to the section page', () {
      expect(authRedirect(st, '$kStaffRoute/nonsense'), kStaffRoute);
      expect(authRedirect(st, '$kStaffRoute/new/x'), kStaffRoute);
      expect(authRedirect(st, '${staffEditRoute(staffUuid1)}/x'), kStaffRoute);
      expect(authRedirect(st, '/more/employeesX'), '/more');
    });
  });

  group('the form', () {
    testWidgets('the default role is assistant and ticks its preset', (
      tester,
    ) async {
      await pumpForm(tester, FakeStaffAccess());
      await openPerms(tester);
      expect(ticked(tester), kRolePresets['assistant']!.toSet());
    });

    testWidgets('a role is enough: what it does is one line', (tester) async {
      final staff = FakeStaffAccess();
      await pumpForm(tester, staff);
      for (final r in kStaffRoles) {
        expect(find.text(roleNoteAr(r)), findsOneWidget, reason: r);
      }
      expect(find.text('11 من 24'), findsOneWidget);
      expect(find.byKey(const Key('perm:view_students')), findsNothing);
    });

    testWidgets('choosing cashier ticks exactly the preset permissions', (
      tester,
    ) async {
      await pumpForm(tester, FakeStaffAccess());
      await openPerms(tester);
      await tester.tap(find.byKey(const Key('role:cashier')));
      await tester.pumpAndSettle();
      expect(ticked(tester), kRolePresets['cashier']!.toSet());
      expect(ticked(tester), hasLength(10));
      await tester.tap(find.byKey(const Key('role:supervisor')));
      await tester.pumpAndSettle();
      expect(ticked(tester), kAllPermissions.toSet());
    });

    testWidgets('every permission shows its Arabic label', (tester) async {
      await pumpForm(tester, FakeStaffAccess());
      await openPerms(tester);
      for (final l in kPermissionLabelsAr.values) {
        expect(find.text(l), findsOneWidget, reason: l);
      }
    });

    testWidgets('a hand-edited tick set asks before a role replaces it', (
      tester,
    ) async {
      await pumpForm(tester, FakeStaffAccess());
      await openPerms(tester);
      await tester.tap(find.byKey(const Key('perm:send_whatsapp')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('role:cashier')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('keepPerms')), findsOneWidget);
      await tester.tap(find.byKey(const Key('keepPerms')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('keepPerms')), findsNothing);
      expect(ticked(tester), contains('send_whatsapp'));
      await tester.tap(find.byKey(const Key('role:supervisor')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('usePreset')));
      await tester.pumpAndSettle();
      expect(ticked(tester), kAllPermissions.toSet());
    });

    testWidgets('a non-owner is never offered ticks they lack', (tester) async {
      final staff = FakeStaffAccess();
      const mine = ['manage_employees', 'view_students', 'view_groups'];
      await pumpForm(tester, staff, role: 'supervisor', perms: mine);
      await openPerms(tester);
      final offered = [
        for (final p in kAllPermissions)
          if (find.byKey(Key('perm:$p')).evaluate().isNotEmpty) p,
      ];
      expect(offered.toSet(), mine.toSet());
      // The assistant preset is cut down to what the caller holds.
      expect(ticked(tester), {'view_students', 'view_groups'});
      await tester.tap(find.byKey(const Key('role:supervisor')));
      await tester.pumpAndSettle();
      expect(ticked(tester), mine.toSet());
      await fillNew(tester);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(staff.creates.single.permissions!.toSet(), mine.toSet());
    });

    testWidgets('validation blocks a bad email or an empty name', (
      tester,
    ) async {
      final staff = FakeStaffAccess();
      await pumpForm(tester, staff);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(staff.creates, isEmpty);
      await fillNew(tester, email: 'not-an-email');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(staff.creates, isEmpty);
    });

    testWidgets('create sends the lower-cased email, role and ticks', (
      tester,
    ) async {
      final staff = FakeStaffAccess();
      await pumpForm(tester, staff);
      await tester.tap(find.byKey(const Key('role:cashier')));
      await tester.pumpAndSettle();
      await fillNew(tester);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final c = staff.creates.single;
      expect(c.email, 'sara@example.com');
      expect(c.displayName, 'سارة');
      expect(c.role, 'cashier');
      expect(c.permissions!.toSet(), kRolePresets['cashier']!.toSet());
    });

    testWidgets('a server refusal is shown in Arabic, never raw', (
      tester,
    ) async {
      final staff = FakeStaffAccess()
        ..createError = const ApiException(
          status: 403,
          code: 'forbidden',
          message: 'You cannot grant or change access beyond your own',
        );
      await pumpForm(tester, staff);
      await fillNew(tester);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text(errorMessageAr('forbidden')), findsOneWidget);
      expect(find.textContaining('beyond'), findsNothing);
      expect(find.byType(InitialPasswordSheet), findsNothing);
    });

    testWidgets('email_taken is translated', (tester) async {
      final staff = FakeStaffAccess()
        ..createError = const ApiException(
          status: 409,
          code: 'email_taken',
          message: 'x',
        );
      await pumpForm(tester, staff);
      await fillNew(tester);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text(errorMessageAr('email_taken')), findsOneWidget);
      expect(find.text(kStaffExistsHintAr), findsOneWidget);
      // The server has no owner-side reset and `email_taken` is global.
      expect(
        kStaffExistsHintAr,
        'الإيميل ده متسجّل قبل كده. استخدم إيميل تاني، أو خلّي صاحبه يدوس «نسيت كلمة السر» في شاشة الدخول.',
      );
    });

    testWidgets('offline: the form says it needs internet, no sheet', (
      tester,
    ) async {
      final staff = FakeStaffAccess()..createError = NetworkException('down');
      await pumpForm(tester, staff);
      await fillNew(tester);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text(offlineText), findsOneWidget);
      expect(find.byType(InitialPasswordSheet), findsNothing);
    });

    testWidgets('without manage_employees nothing is offered', (tester) async {
      final staff = FakeStaffAccess();
      await pumpForm(
        tester,
        staff,
        role: 'cashier',
        perms: const ['view_students'],
      );
      expect(find.byKey(const Key('save')), findsNothing);
      expect(find.byKey(const Key('perm:view_students')), findsNothing);
    });
  });

  group('the initial password sheet', () {
    const expectedText =
        'بقيت مساعد على مدرِس. الإيميل: sara@example.com '
        'كلمة السر المؤقتة: Xk7mPq2Rtz '
        'نزّل تطبيق مدرِس وسجّل الدخول، وهيطلب منك تغيّر كلمة السر.';

    test('the share text is the brief text verbatim', () {
      expect(
        initialPasswordShareText('sara@example.com', 'Xk7mPq2Rtz'),
        expectedText,
      );
    });

    test('wa.me goes to 20 + the number without its 0, else no number', () {
      expect(
        initialPasswordShareUri(
          'sara@example.com',
          'Xk7mPq2Rtz',
          '01012345678',
        ),
        Uri.parse(
          'https://wa.me/201012345678?text=${Uri.encodeComponent(expectedText)}',
        ),
      );
      for (final none in [null, '', '  ', '12']) {
        expect(
          initialPasswordShareUri('sara@example.com', 'Xk7mPq2Rtz', none),
          isNull,
          reason: '$none: never the contact picker with the password in it',
        );
      }
    });

    testWidgets('shows once with copy and share; closing it destroys it', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final staff = FakeStaffAccess();
      final launched = <Uri>[];
      await pumpForm(tester, staff, launched: launched);
      await fillNew(tester, phone: '01012345678');
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text('Xk7mPq2Rtz'), findsOneWidget);
      await tester.tap(find.byKey(const Key('copyPassword')));
      await tester.pumpAndSettle();
      expect(copied, ['Xk7mPq2Rtz']);
      await tester.tap(find.byKey(const Key('sharePassword')));
      await tester.pumpAndSettle();
      expect(
        launched.single.toString(),
        startsWith('https://wa.me/201012345678?text='),
      );
      expect(
        Uri.decodeComponent(launched.single.query.substring(5)),
        expectedText,
      );
      await tester.tap(find.byKey(const Key('closeSheet')));
      await tester.pumpAndSettle();
      expect(find.byType(InitialPasswordSheet), findsNothing);
      expectNoPasswordAnywhere(tester, 'Xk7mPq2Rtz');
    });

    testWidgets('without a number in the form, the sheet asks for it', (
      tester,
    ) async {
      final launched = <Uri>[];
      await pumpForm(tester, FakeStaffAccess(), launched: launched);
      await fillNew(tester);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      MdButton share() =>
          tester.widget<MdButton>(find.byKey(const Key('sharePassword')));
      expect(share().onPressed, isNull);
      final phone = find.descendant(
        of: find.byKey(const Key('sharePhone')),
        matching: find.byType(TextField),
      );
      await tester.enterText(phone, '0101234');
      await tester.pump();
      expect(share().onPressed, isNull, reason: 'never the contact picker');
      await tester.enterText(phone, '01012345678');
      await tester.pump();
      await tester.tap(find.byKey(const Key('sharePassword')));
      expect(
        launched.single.toString(),
        startsWith('https://wa.me/201012345678?text='),
      );
    });

    group('clipboard hygiene', () {
      String? clip;
      void mockClipboard(WidgetTester tester) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              clip = (call.arguments as Map)['text'] as String?;
              return null;
            }
            if (call.method == 'Clipboard.getData') {
              return clip == null ? null : <String, dynamic>{'text': clip};
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
      }

      Future<void> createAndClose(WidgetTester tester) async {
        final staff = FakeStaffAccess();
        await pumpForm(tester, staff);
        await fillNew(tester);
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('copyPassword')));
        await tester.pumpAndSettle();
      }

      testWidgets(
        'closing the sheet clears the clipboard if it holds the password',
        (tester) async {
          clip = null;
          mockClipboard(tester);
          await createAndClose(tester);
          expect(clip, 'Xk7mPq2Rtz');
          await tester.tap(find.byKey(const Key('closeSheet')));
          await tester.pumpAndSettle();
          expect(clip, '');
        },
      );

      testWidgets('closing the sheet leaves other clipboard text alone', (
        tester,
      ) async {
        clip = null;
        mockClipboard(tester);
        await createAndClose(tester);
        clip = 'something else';
        await tester.tap(find.byKey(const Key('closeSheet')));
        await tester.pumpAndSettle();
        expect(clip, 'something else');
      });
    });

    testWidgets('a 409 shows the Arabic hint that the account may exist', (
      tester,
    ) async {
      final staff = FakeStaffAccess()
        ..createError = const ApiException(
          status: 409,
          code: 'conflict',
          message: 'x',
        );
      await pumpForm(tester, staff);
      await fillNew(tester);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      expect(find.text(kStaffExistsHintAr), findsOneWidget);
      expect(find.byType(InitialPasswordSheet), findsNothing);
    });

    testWidgets('the password is not reachable after the sheet is closed', (
      tester,
    ) async {
      final staff = FakeStaffAccess();
      await pumpForm(tester, staff);
      await fillNew(tester);
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('closeSheet')));
      await tester.pumpAndSettle();
      expectNoPasswordAnywhere(tester, 'Xk7mPq2Rtz');
      // The list the server returns never carries it; the form does not reopen it.
      expect(find.byKey(const Key('copyPassword')), findsNothing);
      expect(find.byKey(const Key('sharePassword')), findsNothing);
    });
  });

  group('the list', () {
    final owner = member(
      staffUuid1,
      role: 'owner',
      name: 'المالك',
      perms: kAllPermissions,
    );
    final me = member(staffUuid2, role: 'supervisor', name: 'أنا');
    final other = member(staffUuid3, role: 'cashier', name: 'منى');

    Future<FakeStaffAccess> pumpList(
      WidgetTester tester, {
      List<StaffMember>? members,
      String role = 'supervisor',
      List<String> perms = const ['manage_employees'],
      Object? listError,
      List<String>? opened,
    }) async {
      tallScreen(tester);
      final staff = FakeStaffAccess(members ?? [owner, me, other])
        ..listError = listError;
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(
            AuthReady(
              Claims(
                userId: staffUuid2,
                tenantId: 't1',
                role: role,
                perms: perms,
              ),
              fakeUser,
              fakeTenant,
            ),
          ),
          StaffListPage(
            staff: staff,
            onAdd: () async => opened?.add('new'),
            onEdit: (id) async => opened?.add(id),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return staff;
    }

    testWidgets('shows members with Arabic role labels', (tester) async {
      await pumpList(tester);
      expect(find.text('المالك'), findsWidgets);
      expect(find.text('منى'), findsOneWidget);
      expect(find.text('كاشير'), findsOneWidget);
    });

    testWidgets('edit and toggle are hidden for the owner and for yourself', (
      tester,
    ) async {
      await pumpList(tester);
      expect(find.byKey(const Key('edit:$staffUuid1')), findsNothing);
      expect(find.byKey(const Key('edit:$staffUuid2')), findsNothing);
      expect(find.byKey(const Key('toggle:$staffUuid1')), findsNothing);
      expect(find.byKey(const Key('toggle:$staffUuid2')), findsNothing);
      expect(find.byKey(const Key('edit:$staffUuid3')), findsOneWidget);
      expect(find.byKey(const Key('toggle:$staffUuid3')), findsOneWidget);
    });

    testWidgets('edit and add open their routes', (tester) async {
      final opened = <String>[];
      await pumpList(tester, opened: opened);
      await tester.tap(find.byKey(const Key('edit:$staffUuid3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add')));
      await tester.pumpAndSettle();
      expect(opened, [staffUuid3, 'new']);
    });

    testWidgets('disabling asks first and goes through status', (tester) async {
      final staff = await pumpList(tester);
      await tester.tap(find.byKey(const Key('toggle:$staffUuid3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmNo')));
      await tester.pumpAndSettle();
      expect(staff.updates, isEmpty);
      await tester.tap(find.byKey(const Key('toggle:$staffUuid3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(staff.updates.single.id, staffUuid3);
      expect(staff.updates.single.status, 'disabled');
      expect(staff.updates.single.role, isNull);
      expect(staff.updates.single.permissions, isNull);
      expect(find.text('موقوف'), findsOneWidget);
    });

    testWidgets('enabling a disabled member needs no confirmation', (
      tester,
    ) async {
      final staff = await pumpList(
        tester,
        members: [
          owner,
          me,
          member(staffUuid3, status: 'disabled'),
        ],
      );
      await tester.tap(find.byKey(const Key('toggle:$staffUuid3')));
      await tester.pumpAndSettle();
      expect(staff.updates.single.status, 'active');
      expect(find.text('موقوف'), findsNothing);
    });

    testWidgets('a refusal is shown in Arabic', (tester) async {
      final staff = await pumpList(tester);
      staff.updateError = const ApiException(
        status: 403,
        code: 'forbidden',
        message: 'You cannot grant or change access beyond your own',
      );
      await tester.tap(find.byKey(const Key('toggle:$staffUuid3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(find.text(errorMessageAr('forbidden')), findsOneWidget);
      expect(find.textContaining('beyond'), findsNothing);
    });

    testWidgets('offline shows the requirement and retries', (tester) async {
      final staff = await pumpList(tester, listError: NetworkException('down'));
      expect(find.text(offlineText), findsOneWidget);
      expect(find.byKey(const Key('edit:$staffUuid3')), findsNothing);
      staff.listError = null;
      await tester.tap(find.byKey(const Key('retry')));
      await tester.pumpAndSettle();
      expect(find.text(offlineText), findsNothing);
      expect(find.text('منى'), findsOneWidget);
    });

    testWidgets('fails closed without manage_employees: nothing is fetched', (
      tester,
    ) async {
      final staff = await pumpList(
        tester,
        role: 'cashier',
        perms: const ['view_students'],
      );
      expect(staff.lists, 0);
      expect(find.text('منى'), findsNothing);
      expect(find.byKey(const Key('add')), findsNothing);
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeStaffAccess staff;

    Future<void> pump(WidgetTester tester, String start) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      staff = FakeStaffAccess([
        member(staffUuid2, role: 'cashier', name: 'منى'),
      ]);
      final sync = FakeSyncAccess()..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync, staff: staff),
      );
      await tester.pumpAndSettle();
      router.go(start);
      await tester.pumpAndSettle();
    }

    String location() =>
        router.routerDelegate.currentConfiguration.last.matchedLocation;

    testWidgets('the disable confirm closes on its own context', (
      tester,
    ) async {
      await pump(tester, kStaffRoute);
      await tester.tap(find.byKey(const Key('toggle:$staffUuid2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmNo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmYes')), findsNothing);
      expect(location(), kStaffRoute);
      await tester.tap(find.byKey(const Key('toggle:$staffUuid2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(staff.updates.single.status, 'disabled');
      expect(location(), kStaffRoute);
    });

    testWidgets('the role-change dialog closes on its own context', (
      tester,
    ) async {
      await pump(tester, kStaffNewRoute);
      await openPerms(tester);
      await tester.tap(find.byKey(const Key('perm:send_whatsapp')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('role:cashier')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('keepPerms')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('keepPerms')), findsNothing);
      expect(location(), kStaffNewRoute);
    });

    testWidgets(
      'create: the sheet closes on its own context, then back to the list',
      (tester) async {
        await pump(tester, kStaffRoute);
        await tester.tap(find.byKey(const Key('add')));
        await tester.pumpAndSettle();
        expect(location(), kStaffNewRoute);
        await fillNew(tester);
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        expect(find.text('Xk7mPq2Rtz'), findsOneWidget);
        expect(location(), kStaffNewRoute);
        await tester.tap(find.byKey(const Key('closeSheet')));
        await tester.pumpAndSettle();
        expect(find.byType(InitialPasswordSheet), findsNothing);
        expectNoPasswordAnywhere(tester, 'Xk7mPq2Rtz');
        expect(location(), kStaffRoute);
        expect(find.byKey(const Key('add')), findsOneWidget);
      },
    );

    testWidgets('edit: opens the member, saves role and ticks', (tester) async {
      await pump(tester, kStaffRoute);
      await tester.tap(find.byKey(const Key('edit:$staffUuid2')));
      await tester.pumpAndSettle();
      expect(location(), staffEditRoute(staffUuid2));
      expect(find.byKey(const Key('email')), findsNothing);
      await openPerms(tester);
      await tester.tap(find.byKey(const Key('perm:view_students')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('save')));
      await tester.pumpAndSettle();
      final u = staff.updates.single;
      expect(u.id, staffUuid2);
      expect(u.role, 'cashier');
      expect(u.permissions, isNot(contains('view_students')));
      expect(location(), kStaffRoute);
    });

    testWidgets('a member who forgot his password gets a new one', (
      tester,
    ) async {
      await pump(tester, kStaffRoute);
      await tester.tap(find.byKey(const Key('edit:$staffUuid2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('newPassword')));
      await tester.pumpAndSettle();
      // Asked first: it ends the old one on every phone.
      expect(staff.resets, isEmpty);
      await tester.tap(find.byKey(const Key('newPasswordConfirm')));
      await tester.pumpAndSettle();
      expect(staff.resets, [staffUuid2]);
      final sheet = tester.widget<InitialPasswordSheet>(
        find.byType(InitialPasswordSheet),
      );
      expect((sheet.password, sheet.again), ('Xk7mPq2Rtz', true));
      expect(
        initialPasswordShareText(sheet.email, sheet.password, again: true),
        startsWith('دي كلمة سر جديدة لحسابك على مدرِس.'),
      );
      await tester.tap(find.byKey(const Key('closeSheet')));
      await tester.pumpAndSettle();
      expectNoPasswordAnywhere(tester, 'Xk7mPq2Rtz');
      expect(location(), staffEditRoute(staffUuid2));
      expect(staff.updates, isEmpty);
    });

    testWidgets('editing the owner by a deep link is refused', (tester) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      staff = FakeStaffAccess([
        member(staffUuid1, role: 'owner', name: 'المالك'),
      ]);
      final sync = FakeSyncAccess()..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync, staff: staff),
      );
      await tester.pumpAndSettle();
      router.go(staffEditRoute(staffUuid1));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save')), findsNothing);
      expect(find.text('الحساب ده مبيتعدّلش.'), findsOneWidget);
    });

    testWidgets('editing yourself by a deep link is refused', (tester) async {
      tallScreen(tester);
      // readyAs gives userId 'u1'; the member below has that id.
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      staff = FakeStaffAccess([
        member('00000000-0000-4000-8000-0000000000e1', role: 'supervisor'),
      ]);
      final sync = FakeSyncAccess()..profile = FakeProfileAccess(profileJson());
      auth.set(
        const AuthReady(
          Claims(
            userId: '00000000-0000-4000-8000-0000000000e1',
            tenantId: 't1',
            role: 'owner',
            perms: [],
          ),
          fakeUser,
          fakeTenant,
        ),
      );
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync, staff: staff),
      );
      await tester.pumpAndSettle();
      router.go(staffEditRoute('00000000-0000-4000-8000-0000000000e1'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save')), findsNothing);
    });
  });

  test('no staff source writes the password anywhere durable', () {
    // The password lives only in the sheet's widget. Nothing under
    // lib/features/staff may log, persist or print.
    final banned = RegExp(
      r'debugPrint|\bprint\(|\blog\(|SharedPreferences|local_prefs|LocalPrefs|writeAsString',
    );
    for (final f in Directory('lib/features/staff').listSync()) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      expect(banned.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
    }
  });
}

/// The password is in no Text and no editable text of the current tree.
void expectNoPasswordAnywhere(WidgetTester tester, String password) {
  for (final t in tester.widgetList<Text>(find.byType(Text))) {
    expect(
      (t.data ?? t.textSpan?.toPlainText() ?? '').contains(password),
      isFalse,
    );
  }
  for (final t in tester.widgetList<EditableText>(find.byType(EditableText))) {
    expect(t.controller.text.contains(password), isFalse);
  }
}
