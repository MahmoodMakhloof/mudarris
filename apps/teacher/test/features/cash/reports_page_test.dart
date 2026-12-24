import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/cash/cash_sums.dart';
import 'package:mudarris_teacher/features/cash/reports_page.dart';
import 'package:mudarris_teacher/features/money/money_report_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_cash.dart';
import '../../support/fake_expenses.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_staff.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';

FakeStudentsAccess _roster() => FakeStudentsAccess([
  StudentEntry(
    StudentRow.fromJson(studentJson(_s1, name: 'أحمد علي')),
    pending: false,
  ),
  StudentEntry(
    StudentRow.fromJson(studentJson(_s2, name: 'منى سعيد')),
    pending: false,
  ),
]);

MoneyReport _report() => MoneyReport.fromJson(const {
  'month': '2026-12',
  'expected': '600.00',
  'collected': '450.00',
  'outstanding': '150.00',
  'overdueOutstanding': '0.00',
  'creditTotal': '0.00',
  'counts': {
    'invoices': 2,
    'paid': 1,
    'partial': 1,
    'pending': 0,
    'overdue': 0,
    'cancelled': 0,
  },
});

void main() {
  late FakeCashAccess cash;
  late FakeExpensesAccess expenses;
  late FakeMoneyAccess money;
  late FakeStaffAccess staff;
  final launched = <Uri>[];

  setUp(() {
    launched.clear();
    money = FakeMoneyAccess()..report = _report();
    expenses = FakeExpensesAccess();
    staff = FakeStaffAccess([member('u2', name: 'سارة محمد')]);
    cash = FakeCashAccess(
      initial: [
        cashEntry(_s1, '2026-12-04', '200', id: 'p1', pending: true),
        cashEntry(
          _s2,
          '2026-12-04',
          '150',
          id: 'p2',
          by: 'u2',
          method: PaymentMethod.instapay,
        ),
        cashEntry(
          _s2,
          '2026-12-04',
          '50',
          id: 'p3',
          by: 'u2',
          month: '2026-11',
        ),
        cashEntry(_s1, '2026-12-03', '300', id: 'p4'),
        cashEntry(_s1, '2026-11-30', '90', id: 'p5'),
      ],
    );
  });

  Future<void> pump(
    WidgetTester tester, {
    AuthState? as,
    ReportView view = ReportView.day,
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(as ?? readyAs('owner')),
        ReportsPage(
          money: money,
          cash: cash,
          expenses: expenses,
          students: _roster(),
          staff: staff,
          initial: view,
          launch: (uri) async {
            launched.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inside(String key, String text) =>
      find.descendant(of: find.byKey(Key(key)), matching: find.text(text));

  String shown(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  group('the day', () {
    testWidgets('what was taken, how and by whom, with this phone\'s unsent '
        'payment', (tester) async {
      await pump(tester);
      expect(shown(tester, 'cashDay'), 'النهارده، الجمعة 4 ديسمبر');
      expect(inside('cashTaken', 'من طالبين'), findsOneWidget);
      expect(shown(tester, 'method:cash'), '250 ج.م');
      expect(shown(tester, 'method:instapay'), '150 ج.م');
      // The signed-in one took the payment that is still waiting.
      expect(inside('person:u1', 'إنت'), findsOneWidget);
      expect(inside('person:u2', 'سارة محمد'), findsOneWidget);
      expect(inside('person:u2', 'منهم كاش 50 ج.م'), findsOneWidget);
      expect(cash.kept, {'u2': 'سارة محمد'});
      expect(inside('payment:p1', 'كاش، 5:20 م، لسه ماتأكدتش'), findsOneWidget);
      expect(
        inside('payment:p3', 'كاش، عن نوفمبر 2026، 5:20 م'),
        findsOneWidget,
      );
      // Nothing went out: no sum of what should be in hand.
      expect(find.byKey(const Key('cashInHand')), findsNothing);
    });

    testWidgets('an undone payment is in no sum, and its two names are there', (
      tester,
    ) async {
      final taken = find.descendant(
        of: find.byKey(const Key('cashTaken')),
        matching: find.text('400 ج.م'),
      );
      await pump(tester);
      expect(find.byKey(const Key('undone')), findsNothing);
      expect(taken, findsOneWidget);
      cash.add(
        cashEntry(
          _s1,
          '2026-12-04',
          '250',
          id: 'x1',
          by: 'u2',
          undoneBy: 'owner-of-test',
        ),
      );
      await tester.pumpAndSettle();
      expect(taken, findsOneWidget);
      expect(find.byKey(const Key('payment:x1')), findsNothing);
      expect(find.byKey(const Key('undone:x1')), findsOneWidget);
      expect(find.textContaining('التحصيل: سارة محمد'), findsOneWidget);
      expect(find.text('دفعة واحدة، 250 ج.م. مش محسوبة فوق.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('shareDay')));
      await tester.pumpAndSettle();
      expect(
        launched.single.queryParameters['text'],
        contains('اتلغى بعد ما اتسجّل: دفعة واحدة، 250 ج.م'),
      );
    });

    testWidgets('one written from the day takes from what is in hand', (
      tester,
    ) async {
      cash.entries = [
        ...cash.entries,
        cashEntry(_s1, '2026-12-04', '20', back: true),
      ];
      await pump(tester);
      expect(shown(tester, 'cashInHand'), '230 ج.م');
      await tap(tester, 'addExpense');
      await tester.enterText(find.byKey(const Key('expenseAmount')), '٣٠');
      await tap(tester, 'category:printing');
      await tap(tester, 'saveExpense');
      expect(expenses.saved.single.row.date, '2026-12-04');
      expect(expenses.saved.single.row.amount.toWire(), '30.00');
      expect(shown(tester, 'cashInHand'), '200 ج.م');
    });

    testWidgets('steps back over the days, never past today', (tester) async {
      await pump(tester);
      await tap(tester, 'cashNext');
      expect(cash.asked.map((a) => a.$1).toSet(), {'2026-12-04'});
      await tap(tester, 'cashPrev');
      expect(shown(tester, 'cashDay'), 'الخميس 3 ديسمبر');
      expect(find.byKey(const Key('payment:p4')), findsOneWidget);
      await tap(tester, 'cashPrev');
      expect(find.text('مفيش دفعات.'), findsOneWidget);
      expect(find.byKey(const Key('shareDay')), findsNothing);
      await tap(tester, 'cashNext');
      await tap(tester, 'cashNext');
      expect(shown(tester, 'cashDay'), startsWith('النهارده'));
    });

    testWidgets('its summary goes to WhatsApp with names, not "you"', (
      tester,
    ) async {
      expenses.entries = [
        expenseEntry('e1', '2026-12-04', ExpenseCategory.printing, '30.00'),
        // Another day's.
        expenseEntry('e2', '2026-12-01', ExpenseCategory.rent, '900.00'),
      ];
      await pump(tester);
      await tap(tester, 'shareDay');
      expect(launched.single.queryParameters['text'], '''
تحصيل الجمعة 4 ديسمبر
اتحصّل: 400 ج.م من طالبين
كاش: 250 ج.م
إنستا باي: 150 ج.م
${fakeUser.displayName}: 200 ج.م
سارة محمد: 200 ج.م
مصروفات: 30 ج.م
الكاش اللي المفروض موجود: 220 ج.م''');
    });

    testWidgets('a teacher who takes it all himself sees no list of people', (
      tester,
    ) async {
      cash.entries = [cashEntry(_s1, '2026-12-04', '200')];
      await pump(tester);
      expect(find.text('مين حصّل'), findsNothing);
    });

    testWidgets('without the net the names of the last visit stay', (
      tester,
    ) async {
      cash.kept = {'u2': 'سارة'};
      staff.listError = Exception('offline');
      await pump(tester);
      expect(inside('person:u2', 'سارة'), findsOneWidget);
    });
  });

  group('the month', () {
    testWidgets('what came in without what went out, and each day', (
      tester,
    ) async {
      expenses.entries = [
        expenseEntry(
          'e1',
          '2026-12-01',
          ExpenseCategory.rent,
          '500.00',
          note: 'قاعة السنتر',
        ),
      ];
      await pump(tester, view: ReportView.month);
      expect(shown(tester, 'monthTaken'), '700 ج.م');
      expect(shown(tester, 'monthSpent'), '- 500 ج.م');
      expect(
        tester
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(const Key('monthNet')),
                matching: find.byType(Text),
              ),
            )
            .first
            .data,
        'صافي الشهر',
      );
      expect(
        inside('expense:e1', 'الثلاثاء 1 ديسمبر، قاعة السنتر'),
        findsOneWidget,
      );
      expect(inside('day:2026-12-04', '400 ج.م'), findsOneWidget);
      expect(inside('day:2026-12-03', '300 ج.م'), findsOneWidget);
      await tap(tester, 'day:2026-12-03');
      expect(shown(tester, 'cashDay'), 'الخميس 3 ديسمبر');
      // The day's own tab goes back to today.
      await tap(tester, 'report:day');
      await tap(tester, 'report:month');
      await tap(tester, 'report:day');
      expect(shown(tester, 'cashDay'), startsWith('النهارده'));
    });

    testWidgets('an expense is changed and deleted from its row', (
      tester,
    ) async {
      expenses.entries = [
        expenseEntry('e1', '2026-12-02', ExpenseCategory.other, '80.00'),
      ];
      await pump(tester, view: ReportView.month);
      await tap(tester, 'expense:e1');
      await tester.enterText(find.byKey(const Key('expenseAmount')), '0');
      await tester.pump();
      await tap(tester, 'saveExpense');
      expect(expenses.saved, isEmpty);
      await tester.enterText(find.byKey(const Key('expenseAmount')), '95.5');
      await tester.enterText(find.byKey(const Key('expenseNote')), 'أقلام');
      await tap(tester, 'expenseToday');
      await tap(tester, 'saveExpense');
      final row = expenses.saved.single.row;
      expect(
        (row.id, row.date, row.amount.toWire(), row.note),
        ('e1', '2026-12-04', '95.50', 'أقلام'),
      );
      await tap(tester, 'expense:e1');
      await tap(tester, 'deleteExpense');
      expect(expenses.deleted, ['e1']);
      expect(find.byKey(const Key('expense:e1')), findsNothing);
    });

    testWidgets('last month\'s rent is written again in one tap', (
      tester,
    ) async {
      expenses.entries = [
        expenseEntry(
          'r1',
          '2026-11-02',
          ExpenseCategory.rent,
          '500.00',
          note: 'سنتر النور',
        ),
        expenseEntry('p1', '2026-11-02', ExpenseCategory.printing, '40.00'),
        expenseEntry('w1', '2026-11-28', ExpenseCategory.staff, '900.00'),
        expenseEntry('w2', '2026-12-01', ExpenseCategory.staff, '950.00'),
      ];
      await pump(tester, view: ReportView.month);
      // The salary is written this month already, and printing is not a fixed cost.
      expect(find.byKey(const Key('again:w1')), findsNothing);
      expect(find.byKey(const Key('again:p1')), findsNothing);
      await tap(tester, 'again:r1');
      final row = expenses.saved.single.row;
      expect(
        (row.date, row.category, row.amount.toWire(), row.note),
        ('2026-12-04', ExpenseCategory.rent, '500.00', 'سنتر النور'),
      );
      expect(find.byKey(const Key('again:r1')), findsNothing);
      // Another month is not written into from here.
      await tap(tester, 'cashPrev');
      expect(shown(tester, 'cashMonth'), 'نوفمبر 2026');
      expect(find.byType(MdEmptyState), findsNothing);
      expect(find.text('زي الشهر اللي فات؟'), findsNothing);
    });

    testWidgets('a new expense of an older month starts on its last day', (
      tester,
    ) async {
      await pump(tester, view: ReportView.month);
      await tap(tester, 'cashPrev');
      await tap(tester, 'addExpense');
      await tester.enterText(find.byKey(const Key('expenseAmount')), '10');
      await tap(tester, 'category:transport');
      await tap(tester, 'saveExpense');
      expect(expenses.saved.single.row.date, '2026-11-30');
    });
  });

  group('who sees what', () {
    testWidgets('the invoices are the server\'s, asked for only when opened', (
      tester,
    ) async {
      await pump(tester);
      expect(money.reportCalls, isEmpty);
      await tap(tester, 'report:invoices');
      expect(find.byType(MoneyReportPage), findsOneWidget);
      expect(money.reportCalls, ['2026-12']);
    });

    testWidgets('no reports without the permission, no drawer without the '
        'payments, no names without the assistants', (tester) async {
      await pump(tester, as: readyAs('cashier', ['view_payments']));
      expect(find.text('مش متاح ليك'), findsOneWidget);
      expect(cash.asked, isEmpty);

      await tester.pumpWidget(const SizedBox());
      await pump(tester, as: readyAs('assistant', ['view_reports']));
      expect(find.byType(MoneyReportPage), findsOneWidget);
      expect(find.byKey(const Key('report:day')), findsNothing);
      expect(cash.asked, isEmpty);

      await tester.pumpWidget(const SizedBox());
      await pump(
        tester,
        as: readyAs('assistant', ['view_reports', 'view_payments']),
      );
      expect(staff.lists, 0);
      expect(inside('person:u2', 'مساعد'), findsOneWidget);
    });

    testWidgets('today\'s drawer stands over the invoices and opens the day', (
      tester,
    ) async {
      tallScreen(tester);
      final auth = FakeAuthCubit(readyAs('owner'));
      final router = buildRouter(auth: auth);
      await tester.pumpWidget(
        TeacherApp(
          router: router,
          auth: auth,
          sync: FakeSyncAccess()
            ..students = _roster()
            ..groups = FakeGroupsAccess()
            ..money = money
            ..cash = cash
            ..expenses = expenses
            ..profile = FakeProfileAccess(profileJson()),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/accounts');
      await tester.pumpAndSettle();
      expect(inside('todayCash', '400 ج.م'), findsOneWidget);
      expect(inside('todayCash', 'من طالبين'), findsOneWidget);
      await tap(tester, 'todayCash');
      expect(shown(tester, 'cashDay'), 'النهارده، الجمعة 4 ديسمبر');
      await tap(tester, 'payment:p2');
      expect(find.text('منى سعيد'), findsWidgets);
      expect(find.byType(ReportsPage), findsNothing);
    });
  });

  test('a payment by a method this app does not know is in the total', () {
    final s = CashSums([
      cashEntry(_s1, '2026-12-04', '10', method: PaymentMethod.unknown),
      cashEntry(_s1, '2026-12-04', '5'),
    ], const []);
    expect(s.byMethod, {
      PaymentMethod.cash: Money.parse('5'),
      PaymentMethod.other: Money.parse('10'),
    });
    expect(s.taken, Money.parse('15'));
    expect(s.payers, 1);
  });
}
