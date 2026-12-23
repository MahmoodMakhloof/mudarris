import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/auth/change_password_page.dart';
import 'package:mudarris_teacher/features/auth/login_page.dart';
import 'package:mudarris_teacher/features/auth/pin_lock_page.dart';
import 'package:mudarris_teacher/features/home/home_page.dart';
import 'package:mudarris_teacher/features/registrations/registrations_page.dart';

import '../support/fake_attendance.dart';
import '../support/fake_auth_cubit.dart';
import '../support/fake_groups.dart';
import '../support/fake_money.dart';
import '../support/fake_profile.dart';
import '../support/fake_registrations.dart';
import '../support/fake_sync.dart';
import '../support/pump_app.dart';

void main() {
  late FakeAuthCubit auth;
  late GoRouter router;

  Future<void> pump(
    WidgetTester tester,
    AuthState s, {
    bool settle = true,
  }) async {
    auth = FakeAuthCubit(s);
    router = buildRouter(auth: auth);
    await tester.pumpWidget(
      TeacherApp(router: router, auth: auth, sync: FakeSyncAccess()),
    );
    // A spinner never settles.
    settle
        ? await tester.pumpAndSettle()
        : await tester.pump(const Duration(milliseconds: 50));
  }

  String location() =>
      router.routerDelegate.currentConfiguration.uri.toString();

  testWidgets('boots in Arabic, RTL, on the brand theme', (tester) async {
    await pump(tester, readyAs('owner'));
    final context = tester.element(find.byType(Scaffold).first);
    expect(Localizations.localeOf(context), const Locale('ar'));
    expect(Directionality.of(context), TextDirection.rtl);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.system);
    expect(app.darkTheme!.brightness, Brightness.dark);
  });

  group('signed out', () {
    testWidgets('lands on login', (tester) async {
      await pump(tester, const AuthSignedOut());
      expect(find.byType(LoginPage), findsOneWidget);
      expect(location(), '/login');
    });

    testWidgets('an expired session also goes to login', (tester) async {
      await pump(tester, const AuthExpired('token_reused'));
      expect(find.byType(LoginPage), findsOneWidget);
    });

    testWidgets('app routes are unreachable', (tester) async {
      await pump(tester, const AuthSignedOut());
      router.go('/students');
      await tester.pumpAndSettle();
      expect(find.byType(MdBottomNav), findsNothing);
      expect(location(), '/login');
    });

    testWidgets('login links to signup and forgot-password', (tester) async {
      tallScreen(tester);
      await pump(tester, const AuthSignedOut());
      await tester.tap(find.text('إنشاء حساب جديد'));
      await tester.pumpAndSettle();
      expect(location(), '/signup');
      router.go('/forgot-password');
      await tester.pumpAndSettle();
      expect(location(), '/forgot-password');
    });
  });

  testWidgets('must-change-password goes to change-password', (tester) async {
    await pump(tester, const AuthMustChangePassword(fakeUser, fakeTenant));
    expect(find.byType(ChangePasswordPage), findsOneWidget);
    router.go('/home');
    await tester.pumpAndSettle();
    expect(location(), '/change-password');
  });

  group('AuthLocked redirects every route to the lock page', () {
    testWidgets('a cold start while locked', (tester) async {
      await pump(tester, lockedAs('owner'));
      expect(find.byType(PinLockPage), findsOneWidget);
      expect(find.byType(MdBottomNav), findsNothing);
      expect(location(), '/lock');
    });

    for (final path in [
      '/home',
      '/students',
      '/groups',
      '/accounts',
      '/more',
      '/sync',
      '/nowhere',
    ]) {
      testWidgets('going to $path', (tester) async {
        await pump(tester, lockedAs('owner'));
        router.go(path);
        await tester.pumpAndSettle();
        expect(find.byType(PinLockPage), findsOneWidget);
        expect(location(), '/lock');
      });
    }

    testWidgets('a push is redirected too', (tester) async {
      await pump(tester, lockedAs('owner'));
      router.push('/sync');
      await tester.pumpAndSettle();
      expect(find.byType(PinLockPage), findsOneWidget);
      expect(location(), '/lock');
    });

    testWidgets(
      'locking while on a deep page replaces the shell; Back cannot reveal it',
      (tester) async {
        await pump(tester, readyAs('owner'));
        router.go('/students');
        await tester.pumpAndSettle();
        expect(find.byType(MdBottomNav), findsOneWidget);

        auth.set(lockedAs('owner'));
        await tester.pumpAndSettle();
        expect(find.byType(PinLockPage), findsOneWidget);
        // The shell is gone from the tree, not merely covered.
        expect(find.byType(MdBottomNav), findsNothing);
        expect(find.byType(Scaffold, skipOffstage: false), findsWidgets);
        expect(router.canPop(), isFalse);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(PinLockPage), findsOneWidget);
        expect(find.byType(MdBottomNav), findsNothing);
        expect(location(), '/lock');
      },
    );

    testWidgets('unlocking returns to the app', (tester) async {
      await pump(tester, lockedAs('owner'));
      auth.set(readyAs('owner'));
      await tester.pumpAndSettle();
      expect(find.byType(MdBottomNav), findsOneWidget);
      expect(find.byType(PinLockPage), findsNothing);
      expect(location(), '/home');
    });
  });

  group('AuthStartFailed', () {
    testWidgets('shows an error screen with a retry that calls start()', (
      tester,
    ) async {
      await pump(tester, const AuthStartFailed());
      expect(find.text('تعذّر فتح الجلسة'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);
      expect(auth.starts, 0);
      await tester.tap(find.text('إعادة المحاولة'));
      await tester.pumpAndSettle();
      expect(auth.starts, 1);
    });

    testWidgets('no other route gets past it', (tester) async {
      await pump(tester, const AuthStartFailed());
      router.go('/home');
      await tester.pumpAndSettle();
      expect(find.text('إعادة المحاولة'), findsOneWidget);
      expect(location(), '/start-failed');
    });
  });

  testWidgets('starting shows a splash', (tester) async {
    await pump(tester, const AuthStarting(), settle: false);
    expect(find.byType(MdMark), findsOneWidget);
    expect(location(), '/splash');
  });

  group('permission-gated /more routes', () {
    testWidgets('a cashier on /more/exams is sent to /more', (tester) async {
      await pump(tester, readyAs('cashier', ['collect_payments']));
      router.go('/more/exams');
      await tester.pumpAndSettle();
      expect(location(), '/more');
    });

    testWidgets('an unknown section is sent to /more', (tester) async {
      await pump(tester, readyAs('owner'));
      router.go('/more/nonsense');
      await tester.pumpAndSettle();
      expect(location(), '/more');
    });

    testWidgets('the owner may open exams', (tester) async {
      await pump(tester, readyAs('owner'));
      router.go('/more/exams');
      await tester.pumpAndSettle();
      expect(location(), '/more/exams');
    });

    testWidgets('a holder of view_exams may open exams', (tester) async {
      await pump(tester, readyAs('assistant', ['view_exams']));
      router.go('/more/exams');
      await tester.pumpAndSettle();
      expect(location(), '/more/exams');
    });

    group('nested /more/settings/* match by section prefix', () {
      const nested = [
        'profile',
        'teaching',
        'billing',
        'exemptions',
        'notifications',
        'links',
        'lan',
      ];

      testWidgets('a cashier is sent to /more from every nested page', (
        tester,
      ) async {
        await pump(tester, readyAs('cashier', ['collect_payments']));
        for (final n in nested) {
          router.go('/more/settings/$n');
          await tester.pumpAndSettle();
          expect(location(), '/more', reason: n);
        }
      });

      testWidgets('a holder of manage_settings may open each nested page', (
        tester,
      ) async {
        await pump(tester, readyAs('assistant', ['manage_settings']));
        for (final n in nested) {
          router.go('/more/settings/$n');
          await tester.pumpAndSettle();
          expect(location(), '/more/settings/$n', reason: n);
        }
      });

      testWidgets('an unknown nested page goes to its section', (tester) async {
        await pump(tester, readyAs('owner'));
        router.go('/more/settings/nonsense');
        await tester.pumpAndSettle();
        expect(location(), '/more/settings');
      });

      testWidgets('a prefix lookalike is not the settings section', (
        tester,
      ) async {
        await pump(tester, readyAs('owner'));
        router.go('/more/settingsX');
        await tester.pumpAndSettle();
        expect(location(), '/more');
      });
    });

    test('a group form needs edit_groups, a group page view_groups', () {
      final viewer = readyAs('assistant', ['view_groups']);
      final owner = readyAs('owner');
      for (final loc in ['/groups/new', '/groups/abc/edit']) {
        expect(authRedirect(viewer, loc), '/groups', reason: loc);
        expect(authRedirect(owner, loc), isNull, reason: loc);
      }
      expect(authRedirect(viewer, '/groups'), isNull);
      expect(authRedirect(viewer, '/groups/abc'), isNull);
      for (final loc in ['/groups/new', '/groups/abc', '/groups/abc/x']) {
        expect(authRedirect(readyAs('cashier'), loc), '/groups', reason: loc);
      }
    });

    test('adding a list of students needs edit_students', () {
      final viewer = readyAs('assistant', ['view_students']);
      expect(authRedirect(viewer, '/students/import'), '/students');
      expect(authRedirect(readyAs('owner'), '/students/import'), isNull);
    });

    group('nested /more/exams/* results, paper and essays match by prefix', () {
      const id = '00000000-0000-4000-8000-0000000000f1';
      const sid = '00000000-0000-4000-8000-0000000000a1';
      const results = [
        '/more/exams/$id/results',
        '/more/exams/$id/results/$sid',
      ];
      const grading = [
        '/more/exams/$id/paper',
        '/more/exams/$id/paper/$sid',
        '/more/exams/$id/essays',
      ];

      test('without view_exams every page goes to /more', () {
        final nobody = readyAs('cashier', ['collect_payments']);
        for (final loc in [...results, ...grading]) {
          expect(authRedirect(nobody, loc), '/more', reason: loc);
        }
      });

      test('results need view_results on top of the section', () {
        final viewer = readyAs('assistant', ['view_exams']);
        for (final loc in results) {
          expect(authRedirect(viewer, loc), '/more/exams', reason: loc);
        }
        final reader = readyAs('assistant', ['view_exams', 'view_results']);
        for (final loc in results) {
          expect(authRedirect(reader, loc), isNull, reason: loc);
        }
        for (final loc in grading) {
          expect(authRedirect(reader, loc), '/more/exams', reason: loc);
        }
      });

      test(
        'paper sheets and essays need grade_exams on top of the section',
        () {
          final grader = readyAs('assistant', ['view_exams', 'grade_exams']);
          for (final loc in grading) {
            expect(authRedirect(grader, loc), isNull, reason: loc);
          }
          // grade_exams alone does not open results.
          for (final loc in results) {
            expect(authRedirect(grader, loc), '/more/exams', reason: loc);
          }
          final owner = readyAs('owner');
          for (final loc in [...results, ...grading]) {
            expect(authRedirect(owner, loc), isNull, reason: loc);
          }
        },
      );

      test('lookalikes and unknown nested pages go to the section', () {
        final owner = readyAs('owner');
        for (final loc in [
          '/more/exams/$id/results/not-a-uuid',
          '/more/exams/$id/paper/x/y',
          '/more/exams/$id/essays/$sid',
          '/more/exams/not-a-uuid/results',
        ]) {
          expect(authRedirect(owner, loc), '/more/exams', reason: loc);
        }
      });
    });

    group('nested /more/attendance/* match by section prefix', () {
      test('without view_attendance every page goes to /more', () {
        final cashier = readyAs('cashier', ['collect_payments']);
        for (final loc in ['/more/attendance', '/more/attendance/scan']) {
          expect(authRedirect(cashier, loc), '/more', reason: loc);
        }
      });

      test('the scan page needs mark_attendance on top of the section', () {
        final viewer = readyAs('assistant', ['view_attendance']);
        expect(authRedirect(viewer, '/more/attendance'), isNull);
        expect(
          authRedirect(viewer, '/more/attendance/scan'),
          '/more/attendance',
        );
        final marker = readyAs('assistant', [
          'view_attendance',
          'mark_attendance',
        ]);
        expect(authRedirect(marker, '/more/attendance/scan'), isNull);
        expect(authRedirect(readyAs('owner'), '/more/attendance/scan'), isNull);
      });

      test(
        'an unknown nested page goes to its section, a lookalike to /more',
        () {
          final owner = readyAs('owner');
          expect(
            authRedirect(owner, '/more/attendance/nonsense'),
            '/more/attendance',
          );
          expect(authRedirect(owner, '/more/attendanceX'), '/more');
        },
      );
    });

    group('nested /more/homework/* match by section prefix', () {
      test('without view_homework every page goes to /more', () {
        final cashier = readyAs('cashier', ['collect_payments']);
        for (final loc in ['/more/homework', '/more/homework/anything']) {
          expect(authRedirect(cashier, loc), '/more', reason: loc);
        }
      });

      test('a viewer reaches the page, an unknown nested page goes to it', () {
        final viewer = readyAs('assistant', ['view_homework']);
        expect(authRedirect(viewer, '/more/homework'), isNull);
        expect(
          authRedirect(viewer, '/more/homework/nonsense'),
          '/more/homework',
        );
        expect(authRedirect(readyAs('owner'), '/more/homework'), isNull);
      });

      test('a lookalike goes to /more, attendance rights do not open it', () {
        expect(authRedirect(readyAs('owner'), '/more/homeworkX'), '/more');
        final att = readyAs('assistant', ['view_attendance']);
        expect(authRedirect(att, '/more/homework'), '/more');
      });
    });

    group('nested /more/unpaid/* match by section prefix', () {
      test('without view_invoices every page goes to /more', () {
        final cashier = readyAs('cashier', ['collect_payments']);
        for (final loc in ['/more/unpaid', '/more/unpaid/anything']) {
          expect(authRedirect(cashier, loc), '/more', reason: loc);
        }
      });

      test('a viewer reaches the page, an unknown nested page goes to it', () {
        final viewer = readyAs('assistant', ['view_invoices']);
        expect(authRedirect(viewer, '/more/unpaid'), isNull);
        expect(authRedirect(viewer, '/more/unpaid/nonsense'), '/more/unpaid');
        expect(authRedirect(readyAs('owner'), '/more/unpaid'), isNull);
      });

      test('a lookalike goes to /more, other rights do not open it', () {
        expect(authRedirect(readyAs('owner'), '/more/unpaidX'), '/more');
        final att = readyAs('assistant', ['view_attendance']);
        expect(authRedirect(att, '/more/unpaid'), '/more');
      });
    });

    group('money II nested routes match by section prefix', () {
      test('conflicts need view_payments on top of view_invoices', () {
        final noPay = readyAs('assistant', ['view_invoices']);
        expect(
          authRedirect(noPay, '/more/unpaid/conflicts'),
          '/more/unpaid',
          reason: 'the section is open, the nested page is not',
        );
        final pay = readyAs('assistant', ['view_invoices', 'view_payments']);
        expect(authRedirect(pay, '/more/unpaid/conflicts'), isNull);
        expect(
          authRedirect(readyAs('owner'), '/more/unpaid/conflicts'),
          isNull,
        );
        final onlyPay = readyAs('assistant', ['view_payments']);
        expect(
          authRedirect(onlyPay, '/more/unpaid/conflicts'),
          '/more',
          reason: 'without view_invoices the whole section is closed',
        );
      });

      test('adjustments need view_invoices', () {
        expect(
          authRedirect(
            readyAs('assistant', ['view_invoices']),
            '/more/unpaid/adjustments',
          ),
          isNull,
        );
        expect(
          authRedirect(
            readyAs('assistant', ['collect_payments']),
            '/more/unpaid/adjustments',
          ),
          '/more',
        );
      });

      test('lookalikes and unknown nested pages', () {
        final owner = readyAs('owner');
        expect(authRedirect(owner, '/more/unpaid/conflictsX'), '/more/unpaid');
        expect(authRedirect(owner, '/more/unpaid/conflicts/x'), '/more/unpaid');
        expect(authRedirect(owner, '/more/unpaidX/conflicts'), '/more');
      });

      test('reports need view_reports', () {
        expect(
          authRedirect(readyAs('assistant', ['view_reports']), '/more/reports'),
          isNull,
        );
        expect(
          authRedirect(
            readyAs('assistant', ['view_invoices']),
            '/more/reports',
          ),
          '/more',
        );
      });

      test('the billing calendar needs manage_settings', () {
        expect(
          authRedirect(
            readyAs('assistant', ['manage_settings']),
            '/more/settings/calendar',
          ),
          isNull,
        );
        expect(
          authRedirect(
            readyAs('assistant', ['view_invoices']),
            '/more/settings/calendar',
          ),
          '/more',
        );
        expect(
          authRedirect(readyAs('owner'), '/more/settings/calendarX'),
          '/more/settings',
        );
      });
    });

    test('no claims fails closed', () {
      expect(authRedirect(const AuthSignedOut(), '/more/exams'), '/login');
    });
  });

  group('first-run onboarding in the shell', () {
    testWidgets('an owner with no subjects is shown onboarding on /home', (
      tester,
    ) async {
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      final sync = FakeSyncAccess()
        ..profile = FakeProfileAccess(profileJson(subjects: const []));
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
      expect(find.text('الخطوة 1 من 3'), findsOneWidget);
    });

    testWidgets('with subjects the shell shows', (tester) async {
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      final sync = FakeSyncAccess()..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
      expect(find.text('الخطوة 1 من 3'), findsNothing);
      expect(find.byType(MdBottomNav), findsOneWidget);
    });
  });

  testWidgets('/sync without controls shows an Arabic unavailable state', (
    tester,
  ) async {
    await pump(tester, readyAs('owner'));
    router.push('/sync');
    await tester.pumpAndSettle();
    expect(find.text('المزامنة غير متاحة الآن'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  group('home tab', () {
    Future<void> pumpHome(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      final sync = FakeSyncAccess()
        ..profile = FakeProfileAccess(profileJson())
        ..groups = FakeGroupsAccess()
        ..money = FakeMoneyAccess()
        ..attendance = FakeAttendanceAccess()
        ..registrations = FakeRegistrationsAccess();
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('/home, the shell first branch, is the dashboard', (
      tester,
    ) async {
      await pumpHome(tester);
      expect(location(), '/home');
      expect(find.byType(HomePage), findsOneWidget);
    });

    testWidgets('a tile pushes its /more page and Back returns home', (
      tester,
    ) async {
      await pumpHome(tester);
      await tester.tap(find.byKey(const Key('tile:registrations')));
      await tester.pumpAndSettle();
      expect(find.byType(RegistrationsPage), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(RegistrationsPage), findsNothing);
      expect(find.byType(HomePage), findsOneWidget);
    });

    testWidgets('the month total switches to the invoices tab', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byKey(const Key('hero:collected')));
      await tester.pumpAndSettle();
      expect(location(), '/accounts');
    });
  });
}
