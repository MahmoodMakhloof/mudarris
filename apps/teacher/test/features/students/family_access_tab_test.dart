import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/students/tabs/family_access_tab.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _id = '00000000-0000-4000-8000-0000000000a1';

StudentTabContext ctx(FakeAccessCodes codes, {List<Uri>? launched}) =>
    StudentTabContext(
      student: StudentRow.fromJson(
        studentJson(_id, parentPhone: '01012345678'),
      ),
      students: FakeStudentsAccess(),
      accessCodes: codes,
      copy: TeacherCopy(TeacherProfileRow.fromJson(profileJson())),
      launch: (u) async {
        launched?.add(u);
        return true;
      },
    );

Widget tab(
  FakeAccessCodes codes, {
  String role = 'owner',
  List<String> perms = const [],
  List<Uri>? launched,
}) => wrapApp(
  FakeAuthCubit(readyAs(role, perms)),
  Builder(
    builder: (c) => familyAccessTab.builder(c, ctx(codes, launched: launched)),
  ),
);

void main() {
  testWidgets('hides itself without manage_access_codes', (tester) async {
    final codes = FakeAccessCodes();
    await tester.pumpWidget(
      tab(codes, role: 'assistant', perms: const ['view_students']),
    );
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB-CCCC'), findsNothing);
    expect(find.byKey(const Key('rotate:parent')), findsNothing);
  });

  testWidgets('the tab host drops the tab without the permission', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('assistant', const ['view_students'])),
        StudentDetailPage(
          students: FakeStudentsAccess([studentEntry(_id)]),
          studentId: _id,
          tabs: kStudentTabs,
          accessCodes: FakeAccessCodes(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('العائلة'), findsNothing);
  });

  testWidgets('shows both codes and the devices', (tester) async {
    final codes = FakeAccessCodes(
      devices: [
        device('d1'),
        device('d2', scope: 'student', name: null),
      ],
    );
    await tester.pumpWidget(tab(codes));
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB-CCCC'), findsOneWidget);
    expect(find.text('DDDD-EEEE-FFFF'), findsOneWidget);
    expect(find.text('Pixel'), findsOneWidget);
    expect(find.text('موبايل'), findsOneWidget);
    // Nobody is asked for his consent: nothing about it.
    expect(find.byKey(const Key('consentCard')), findsNothing);
  });

  group('while guardians are asked for their consent', () {
    Future<void> press(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    testWidgets('the link goes to him, and the paper can be printed', (
      tester,
    ) async {
      tallScreen(tester);
      final launched = <Uri>[];
      await tester.pumpWidget(
        tab(FakeAccessCodes()..consentStatus = 'none', launched: launched),
      );
      await tester.pumpAndSettle();
      expect(find.text('لسه'), findsOneWidget);
      await press(tester, 'sendConsent');
      expect(launched.single.host, 'wa.me');
      expect(
        Uri.splitQueryString(launched.single.query)['text'],
        allOf(contains('موافقة'), endsWith('/parent#AAAA-BBBB-CCCC')),
      );
      await press(tester, 'printConsent');
      expect(launched.last.toString(), 'https://mudarris.online/consent');
    });

    testWidgets('a signed paper is recorded with the name on it', (
      tester,
    ) async {
      tallScreen(tester);
      final codes = FakeAccessCodes()..consentStatus = 'none';
      await tester.pumpWidget(tab(codes));
      await tester.pumpAndSettle();
      await press(tester, 'paperConsent');
      await tester.enterText(find.byKey(const Key('guardianName')), 'ط');
      await press(tester, 'savePaperConsent');
      expect(codes.recorded, isEmpty);
      await tester.enterText(find.byKey(const Key('guardianName')), 'طارق حسن');
      await press(tester, 'savePaperConsent');
      expect(codes.recorded.single, (given: true, guardianName: 'طارق حسن'));
      expect(find.text('وافق'), findsOneWidget);
      expect(
        find.text('طارق حسن، 24 ديسمبر 2026، على ورقة ممضية'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('sendConsent')), findsNothing);
    });

    testWidgets('a consent taken back asks first', (tester) async {
      tallScreen(tester);
      final codes = FakeAccessCodes()..consentStatus = 'given';
      await tester.pumpWidget(tab(codes));
      await tester.pumpAndSettle();
      await press(tester, 'withdrawConsent');
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(codes.recorded, isEmpty);
      await press(tester, 'withdrawConsent');
      await press(tester, 'confirmWithdraw');
      expect(codes.recorded.single, (given: false, guardianName: null));
      expect(find.text('سحبها'), findsOneWidget);
      expect(find.byKey(const Key('sendConsent')), findsOneWidget);
    });

    testWidgets('who may not edit students sends the link, no more', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(
        tab(
          FakeAccessCodes()..consentStatus = 'none',
          role: 'assistant',
          perms: const ['view_students', 'manage_access_codes'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sendConsent')), findsOneWidget);
      expect(find.byKey(const Key('paperConsent')), findsNothing);
    });

    testWidgets('the codes do not wait for it', (tester) async {
      tallScreen(tester);
      await tester.pumpWidget(
        tab(
          FakeAccessCodes()
            ..consentStatus = 'none'
            ..consentError = Exception('x'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('AAAA-BBBB-CCCC'), findsOneWidget);
      expect(find.byKey(const Key('consentCard')), findsNothing);
    });
  });

  testWidgets('rotate asks first, then shows the new code', (tester) async {
    tallScreen(tester);
    final codes = FakeAccessCodes();
    await tester.pumpWidget(tab(codes));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rotate:parent')));
    await tester.pumpAndSettle();
    expect(codes.rotated, isEmpty);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(codes.rotated, isEmpty);
    await tester.tap(find.byKey(const Key('rotate:parent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmRotate')));
    await tester.pumpAndSettle();
    expect(codes.rotated, [AccessScope.parent]);
    expect(find.text('NEWP-NEWP-NEWP'), findsOneWidget);
    expect(find.text('AAAA-BBBB-CCCC'), findsNothing);
  });

  testWidgets(
    'a failing devices call keeps the codes and shows an inline error',
    (tester) async {
      final codes = FakeAccessCodes()
        ..devicesError = const ApiException(
          code: 'network',
          message: 'x',
          status: 0,
        );
      await tester.pumpWidget(tab(codes));
      await tester.pumpAndSettle();
      expect(find.text('AAAA-BBBB-CCCC'), findsOneWidget);
      expect(find.text('DDDD-EEEE-FFFF'), findsOneWidget);
      expect(find.byKey(const Key('devicesError')), findsOneWidget);
      expect(find.byKey(const Key('retryDevices')), findsOneWidget);
      codes.devicesError = null;
      codes.devs = [device('d1')];
      await tester.tap(find.byKey(const Key('retryDevices')));
      await tester.pumpAndSettle();
      expect(find.text('Pixel'), findsOneWidget);
      expect(find.byKey(const Key('devicesError')), findsNothing);
    },
  );

  group('under the real router shell', () {
    late FakeAccessCodes codes;
    late GoRouter router;

    Future<void> openFamilyTab(WidgetTester tester) async {
      tallScreen(tester);
      codes = FakeAccessCodes();
      final auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      final sync = FakeSyncAccess()
        ..students = FakeStudentsAccess([studentEntry(_id)])
        ..groups = FakeGroupsAccess()
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync, accessCodes: codes),
      );
      await tester.pumpAndSettle();
      router.go('/students/$_id');
      await tester.pumpAndSettle();
      // The tab bar scrolls: the last tab can be off screen with six tabs.
      await tester.ensureVisible(find.text('العائلة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('العائلة'));
      await tester.pumpAndSettle();
    }

    testWidgets('confirming rotates, the dialog closes, the new code shows', (
      tester,
    ) async {
      await openFamilyTab(tester);
      await tester.tap(find.byKey(const Key('rotate:parent')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmRotate')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmRotate')));
      await tester.pumpAndSettle();
      expect(codes.rotated, [AccessScope.parent]);
      expect(find.byKey(const Key('confirmRotate')), findsNothing);
      expect(find.text('NEWP-NEWP-NEWP'), findsOneWidget);
    });

    testWidgets('cancelling closes the dialog and rotates nothing', (
      tester,
    ) async {
      await openFamilyTab(tester);
      await tester.tap(find.byKey(const Key('rotate:student')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(codes.rotated, isEmpty);
      expect(find.byKey(const Key('confirmRotate')), findsNothing);
      expect(find.text('DDDD-EEEE-FFFF'), findsOneWidget);
    });
  });

  testWidgets('revoking a device removes it', (tester) async {
    final codes = FakeAccessCodes(devices: [device('d1')]);
    await tester.pumpWidget(tab(codes));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('revoke:d1')));
    await tester.pumpAndSettle();
    expect(codes.revoked, ['d1']);
    expect(find.text('Pixel'), findsNothing);
  });

  testWidgets('share opens the wa.me link of the parent', (tester) async {
    final launched = <Uri>[];
    await tester.pumpWidget(tab(FakeAccessCodes(), launched: launched));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('share:parent')));
    await tester.pumpAndSettle();
    expect(
      launched.single.toString(),
      startsWith('https://wa.me/201012345678?text='),
    );
    await tester.tap(find.byKey(const Key('share:student')));
    await tester.pumpAndSettle();
    expect(
      Uri.splitQueryString(launched.last.query)['text'],
      startsWith('كود الطالب'),
    );
  });

  testWidgets('offline shows a message and retry reloads', (tester) async {
    final codes = FakeAccessCodes()
      ..error = const ApiException(code: 'network', message: 'x', status: 0);
    await tester.pumpWidget(tab(codes));
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB-CCCC'), findsNothing);
    expect(find.byKey(const Key('retry')), findsOneWidget);
    codes.error = null;
    await tester.tap(find.byKey(const Key('retry')));
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB-CCCC'), findsOneWidget);
  });
}
