import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/data/session/session_outbox.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/settings/lan_exam_settings_page.dart';
import 'package:mudarris_teacher/features/settings/settings_page.dart';
import 'package:mudarris_teacher/features/shell/more_page.dart';
import 'package:mudarris_teacher/l10n/gen/app_localizations.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/pump_app.dart';

class _MockAuth extends MockCubit<AuthState> implements AuthCubit {}

PendingCommand cmd(String id, String type, [String p = '{}']) =>
    PendingCommand(commandId: id, type: type, payload: p);

class _Lan implements LanSecretSource {
  int rotations = 0;
  @override
  Future<int> currentVersion() async => 1;
  @override
  Future<int> rotate() async => ++rotations;
}

/// A real StatefulShellRoute: the page lives in a branch navigator, so a dialog
/// popped with the page context would pop the branch, not the dialog.
Widget shellApp(AuthCubit auth, Widget page, {String? lan}) {
  final router = GoRouter(
    initialLocation: '/a',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (c, s, shell) => Scaffold(body: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/a', builder: (c, s) => page)],
          ),
        ],
      ),
    ],
  );
  return BlocProvider<AuthCubit>.value(
    value: auth,
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('ar'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: MdTheme.light(),
    ),
  );
}

void main() {
  late _MockAuth auth;
  final entries = [cmd('1', 'payment.record', '{"amount":"10.00"}')];

  setUp(() {
    auth = _MockAuth();
    when(() => auth.state).thenReturn(readyAs('cashier', ['collect_payments']));
    when(() => auth.logout(force: any(named: 'force'))).thenAnswer((_) async {});
  });

  testWidgets('a cashier sees the logout row on More and gets the typed dialog', (
    tester,
  ) async {
    tallScreen(tester);
    when(() => auth.logout()).thenThrow(OutboxNotEmpty(1, entries));
    await tester.pumpWidget(wrapApp(auth, const MorePage()));
    await tester.pumpAndSettle();
    expect(find.text('الإعدادات'), findsNothing);
    await tester.tap(find.text('تسجيل الخروج'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('droppedList')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('forceWord')), 'حذف');
    await tester.pump();
    await tester.tap(find.byKey(const Key('forceContinue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('forceFinal')));
    await tester.pumpAndSettle();
    verify(() => auth.logout(force: true)).called(1);
  });

  testWidgets('force logout completes under a real StatefulShellRoute', (
    tester,
  ) async {
    tallScreen(tester);
    when(() => auth.logout()).thenThrow(OutboxNotEmpty(1, entries));
    await tester.pumpWidget(
      shellApp(auth, SettingsPage(onOpen: (_) {})),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('تسجيل الخروج'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('forceWord')), 'حذف');
    await tester.pump();
    await tester.tap(find.byKey(const Key('forceContinue')));
    await tester.pumpAndSettle();
    // Dialog 1 is gone, dialog 2 is up, and the page is still there.
    expect(find.byKey(const Key('forceWord')), findsNothing);
    expect(find.byKey(const Key('forceFinal')), findsOneWidget);
    await tester.tap(find.byKey(const Key('forceFinal')));
    await tester.pumpAndSettle();
    verify(() => auth.logout(force: true)).called(1);
    expect(find.byKey(const Key('forceFinal')), findsNothing);
    expect(find.text('تسجيل الخروج'), findsOneWidget, reason: 'page kept');
  });

  testWidgets('cancel under a shell route closes only the dialog', (
    tester,
  ) async {
    tallScreen(tester);
    when(() => auth.logout()).thenThrow(OutboxNotEmpty(1, entries));
    await tester.pumpWidget(shellApp(auth, SettingsPage(onOpen: (_) {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تسجيل الخروج'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('forceCancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('droppedList')), findsNothing);
    expect(find.text('تسجيل الخروج'), findsOneWidget);
    verifyNever(() => auth.logout(force: true));
  });

  testWidgets('the rotate confirm works under a shell route', (tester) async {
    tallScreen(tester);
    when(() => auth.state).thenReturn(readyAs('owner'));
    final lan = _Lan();
    await tester.pumpWidget(shellApp(auth, LanExamSettingsPage(source: lan)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rotate')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير السر').last);
    await tester.pumpAndSettle();
    expect(lan.rotations, 1);
    expect(find.byKey(const Key('rotate')), findsOneWidget);
  });

  testWidgets('the list is re-fetched before the final drop; a changed list '
      'is shown again', (tester) async {
    tallScreen(tester);
    var calls = 0;
    when(() => auth.logout()).thenAnswer((_) async {
      calls++;
      throw OutboxNotEmpty(
        calls == 1 ? 1 : 2,
        calls == 1 ? entries : [...entries, cmd('2', 'payment.record', '{"amount":"5.00"}')],
      );
    });
    await tester.pumpWidget(wrapApp(auth, const MorePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تسجيل الخروج'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('forceWord')), 'حذف');
    await tester.pump();
    await tester.tap(find.byKey(const Key('forceContinue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('forceFinal')));
    await tester.pumpAndSettle();
    verifyNever(() => auth.logout(force: true));
    // The list is up again, now with both payments.
    expect(find.byKey(const Key('droppedList')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('droppedList')),
        matching: find.byType(Text),
      ),
      findsNWidgets(2),
    );
  });
}
