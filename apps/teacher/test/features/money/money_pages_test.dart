import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/features/money/adjustments_page.dart';
import 'package:mudarris_teacher/features/money/billing_calendar_page.dart';
import 'package:mudarris_teacher/features/money/money_report_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_cash.dart';
import '../../support/fake_expenses.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';

FakeStudentsAccess roster() =>
    FakeStudentsAccess([studentEntry(_s1, name: 'سلمى')]);

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

MoneyReport report({String expected = '600.00'}) => MoneyReport.fromJson({
  'month': '2026-12',
  'expected': expected,
  'collected': '350.00',
  'outstanding': '250.00',
  'overdueOutstanding': '100.00',
  'creditTotal': '50.00',
  'counts': {
    'invoices': 4,
    'paid': 1,
    'partial': 1,
    'pending': 1,
    'overdue': 1,
    'cancelled': 1,
  },
});

void main() {
  group('adjustments page', () {
    late FakeMoneyAccess money;
    setUp(() {
      money = FakeMoneyAccess()
        ..adjustments = [
          adjustmentRow(_s1, n: 1, delta: '20.00'),
          adjustmentRow(_s1, n: 2, delta: '-15.50', reason: 'calendar_changed'),
        ];
    });

    Future<void> open(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      await tester.pumpWidget(
        app(
          AdjustmentsPage(money: money, students: roster()),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists the proposals with signed amounts and reasons', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('+20 ج.م'), findsOneWidget);
      expect(find.text('-15.50 ج.م'), findsOneWidget);
      expect(find.textContaining('تغيّرت قواعد الحساب'), findsOneWidget);
      expect(find.textContaining('تغيّر تقويم الشهر'), findsOneWidget);
    });

    testWidgets('confirm and dismiss send their own commands', (tester) async {
      await open(tester);
      final a = adjustmentRow(_s1, n: 1).id;
      final b = adjustmentRow(_s1, n: 2).id;
      // The button says what it does to the invoice.
      expect(find.text('زوّد 20 ج.م'), findsOneWidget);
      expect(find.text('نزّل 15.50 ج.م'), findsOneWidget);
      await tester.tap(find.byKey(Key('confirm:$a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('dismiss:$b')));
      await tester.pumpAndSettle();
      expect(money.decisions, ['confirm:$a', 'dismiss:$b']);
      expect(find.text('مفيش تعديلات مقترحة'), findsOneWidget);
    });

    testWidgets('a rejected decision shows the message and keeps the card', (
      tester,
    ) async {
      await open(tester);
      money.actionError = const CollectInputError(
        'id',
        'التعديل ده اتبت فيه قبل كده',
      );
      final a = adjustmentRow(_s1, n: 1).id;
      await tester.tap(find.byKey(Key('confirm:$a')));
      await tester.pumpAndSettle();
      expect(find.text('التعديل ده اتبت فيه قبل كده'), findsOneWidget);
      expect(find.byKey(Key('confirm:$a')), findsOneWidget);
    });

    testWidgets('view_invoices only: shown, no buttons; none: closed', (
      tester,
    ) async {
      await open(tester, role: 'assistant', perms: const ['view_invoices']);
      expect(find.text('+20 ج.م'), findsOneWidget);
      expect(find.byType(MdButton), findsNothing);
    });

    testWidgets('without view_invoices it is closed', (tester) async {
      await open(tester, role: 'assistant', perms: const ['collect_payments']);
      expect(find.text('مش متاح ليك'), findsOneWidget);
      expect(find.text('+20 ج.م'), findsNothing);
    });
  });

  group('billing calendar page', () {
    late FakeMoneyAccess money;

    Future<void> open(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      money = FakeMoneyAccess(todayValue: '2026-12-04')
        ..calendar = {'2026-11': 50};
      await tester.pumpWidget(
        app(
          BillingCalendarPage(money: money),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    test('the months run from today + 2 back nine', () {
      final m = calendarMonths('2026-12-04');
      expect(m.first, '2027-02');
      expect(m.last, '2026-03');
      expect(m, hasLength(12));
    });

    testWidgets('shows the stored percent; a preset sends {month, percent}', (
      tester,
    ) async {
      await open(tester);
      expect(find.byKey(const Key('percent:2026-11')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('percent:2026-11'))).data,
        '50%',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('percent:2026-12'))).data,
        '100%',
      );
      await tester.tap(find.byKey(const Key('cal:2026-12:0')));
      await tester.pumpAndSettle();
      expect(money.calendarSets, [('2026-12', 0)]);
      expect(
        tester.widget<Text>(find.byKey(const Key('percent:2026-12'))).data,
        '0%',
      );
      await tester.tap(find.byKey(const Key('cal:2026-12:100')));
      await tester.pumpAndSettle();
      expect(money.calendarSets.last, ('2026-12', 100));
    });

    testWidgets('a custom percent: Arabic digits, 0..100 only', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('cal:2026-12:custom')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('percentField')), '١٠١');
      await tester.tap(find.byKey(const Key('percentSave')));
      await tester.pumpAndSettle();
      expect(find.text('اكتب رقم صحيح من 0 لـ 100'), findsOneWidget);
      expect(money.calendarSets, isEmpty);
      await tester.enterText(find.byKey(const Key('percentField')), '٧٥');
      await tester.tap(find.byKey(const Key('percentSave')));
      await tester.pumpAndSettle();
      expect(money.calendarSets.single, ('2026-12', 75));
      expect(find.byKey(const Key('percentField')), findsNothing);
    });

    testWidgets('without manage_settings it is closed (fail closed)', (
      tester,
    ) async {
      await open(tester, role: 'assistant', perms: const ['view_invoices']);
      expect(find.byKey(const Key('cal:2026-12:0')), findsNothing);
    });
  });

  group('month report page', () {
    late FakeMoneyAccess money;

    Future<void> open(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      await tester.pumpWidget(
        app(
          MoneyReportPage(money: money, initialMonth: '2026-12'),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the numbers the server reports', (tester) async {
      money = FakeMoneyAccess()..report = report();
      await open(tester);
      expect(money.reportCalls, ['2026-12']);
      expect(find.text('600 ج.م'), findsOneWidget);
      expect(find.text('350 ج.م'), findsOneWidget);
      expect(find.text('250 ج.م'), findsOneWidget);
      expect(find.text('100 ج.م'), findsOneWidget);
      expect(find.text('50 ج.م'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('cOverdue'))).data, '1');
      expect(
        tester.widget<Text>(find.byKey(const Key('cCancelled'))).data,
        '1',
      );
    });

    testWidgets('moving the month asks for that month', (tester) async {
      money = FakeMoneyAccess()..report = report();
      await open(tester);
      await tester.tap(find.byKey(const Key('reportPrev')));
      await tester.pumpAndSettle();
      expect(money.reportCalls, ['2026-12', '2026-11']);
    });

    testWidgets('offline: a clear Arabic state, no numbers, and a retry', (
      tester,
    ) async {
      money = FakeMoneyAccess()
        ..reportError = const MoneyReportException(
          'مفيش اتصال بالإنترنت. التقرير بيتحمّل من النت بس.',
          offline: true,
        );
      await open(tester);
      expect(find.byKey(const Key('reportOffline')), findsOneWidget);
      expect(find.text('مفيش اتصال بالإنترنت'), findsOneWidget);
      expect(find.byKey(const Key('reportExpected')), findsNothing);
      expect(find.textContaining('ج.م'), findsNothing);
      // Back online: retry shows the data.
      money
        ..reportError = null
        ..report = report();
      await tester.tap(find.byKey(const Key('reportRetry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reportOffline')), findsNothing);
      expect(find.text('600 ج.م'), findsOneWidget);
    });

    testWidgets('a server error is shown as an error, not zeros', (
      tester,
    ) async {
      money = FakeMoneyAccess()
        ..reportError = const MoneyReportException(
          'مقدرناش نحمّل التقرير. جرّب تاني.',
        );
      await open(tester);
      expect(find.byKey(const Key('reportError')), findsOneWidget);
      expect(find.byKey(const Key('reportCollected')), findsNothing);
    });

    testWidgets('an unexpected exception is an error state too', (
      tester,
    ) async {
      money = FakeMoneyAccess()..reportError = StateError('boom');
      await open(tester);
      expect(find.byKey(const Key('reportError')), findsOneWidget);
    });

    testWidgets('without view_reports it is closed', (tester) async {
      money = FakeMoneyAccess()..report = report();
      await open(tester, role: 'assistant', perms: const ['view_invoices']);
      expect(find.text('مش متاح ليك'), findsOneWidget);
      expect(money.reportCalls, isEmpty);
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeMoneyAccess money;

    Future<void> pump(WidgetTester tester) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
      money = FakeMoneyAccess(todayValue: '2026-12-04')
        ..report = report()
        ..adjustments = [adjustmentRow(_s1)];
      final sync = FakeSyncAccess()
        ..students = roster()
        ..groups = FakeGroupsAccess()
        ..money = money
        ..cash = FakeCashAccess()
        ..expenses = FakeExpensesAccess()
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('/more/reports?view=invoices shows the report', (tester) async {
      await pump(tester);
      router.go('/more/reports?view=invoices');
      await tester.pumpAndSettle();
      expect(find.byType(MoneyReportPage), findsOneWidget);
      expect(money.reportCalls, ['2026-12']);
    });

    testWidgets(
      'the custom percent dialog from settings closes on its own context',
      (tester) async {
        await pump(tester);
        router.go('/more/settings');
        await tester.pumpAndSettle();
        await tester.tap(find.text('تقويم الحساب'));
        await tester.pumpAndSettle();
        expect(find.byType(BillingCalendarPage), findsOneWidget);
        await tester.tap(find.byKey(const Key('cal:2026-12:custom')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('percentField')), '25');
        await tester.tap(find.byKey(const Key('percentSave')));
        await tester.pumpAndSettle();
        expect(money.calendarSets.single, ('2026-12', 25));
        expect(find.byKey(const Key('percentField')), findsNothing);
        expect(find.byType(BillingCalendarPage), findsOneWidget);
      },
    );

    testWidgets('unpaid links to the proposed adjustments', (tester) async {
      await pump(tester);
      router.go('/more/unpaid');
      await tester.pumpAndSettle();
      expect(find.text('تعديلات مقترحة (1)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('openAdjustments')));
      await tester.pumpAndSettle();
      expect(find.byType(AdjustmentsPage), findsOneWidget);
    });
  });
}
