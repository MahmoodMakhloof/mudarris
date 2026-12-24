import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/core/tenant_clock.dart';
import 'package:mudarris_teacher/features/money/invoices_ahead.dart';
import 'package:mudarris_teacher/features/money/invoices_page.dart';
import 'package:mudarris_teacher/features/money/unpaid_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';

void main() {
  test('the invoices of a month are ahead until its bill day', () {
    const d = BillDays(today: '2026-12-24', billDay: 25);
    expect(d.comesOn('2026-12'), '2026-12-25');
    expect(d.comesOn('2027-01'), '2027-01-25');
    expect(d.comesOn('2026-11'), isNull);
    expect(
      const BillDays(today: '2026-12-25', billDay: 25).comesOn('2026-12'),
      isNull,
    );
  });

  group('before the bill day an empty list is not «everybody paid»', () {
    setUp(() => phoneClock = () => DateTime.utc(2026, 12, 10, 10));
    tearDown(() => phoneClock = DateTime.now);

    late int opened;
    final money = FakeMoneyAccess();
    final roster = FakeStudentsAccess([studentEntry(_s1, name: 'سلمى')]);
    Future<void> pump(
      WidgetTester tester,
      Widget page, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      opened = 0;
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          KeyedSubtree(key: UniqueKey(), child: page),
        ),
      );
      await tester.pumpAndSettle();
    }

    FakeProfileAccess billing(int day) =>
        FakeProfileAccess(profileJson(billDay: day));

    testWidgets('who owes', (tester) async {
      Widget page(int day) => UnpaidPage(
        money: money,
        students: roster,
        profile: billing(day),
        onOpenRules: () => opened++,
      );
      await pump(tester, page(25));
      expect(find.text('محدش عليه فلوس'), findsNothing);
      expect(find.text('فواتير ديسمبر لسه مانزلتش'), findsOneWidget);
      expect(
        find.textContaining('بتنزل لوحدها يوم 25 ديسمبر.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('changeBillDay')));
      expect(opened, 1);
      // Who may not change the settings is only told.
      await pump(
        tester,
        page(25),
        role: 'cashier',
        perms: const ['view_invoices', 'collect_payments'],
      );
      expect(find.text('فواتير ديسمبر لسه مانزلتش'), findsOneWidget);
      expect(find.byKey(const Key('changeBillDay')), findsNothing);

      await pump(tester, page(1));
      expect(find.text('محدش عليه فلوس'), findsOneWidget);
    });

    testWidgets('the month, and the months after it', (tester) async {
      await pump(
        tester,
        InvoicesPage(
          money: money,
          students: roster,
          profile: billing(1),
          initialMonth: '2026-12',
        ),
      );
      expect(find.text('مفيش فواتير'), findsOneWidget);
      await tester.tap(find.byKey(const Key('nextMonth')));
      await tester.pumpAndSettle();
      expect(find.text('فواتير يناير لسه مانزلتش'), findsOneWidget);
      expect(find.textContaining('يوم 1 يناير'), findsOneWidget);
    });

    testWidgets('nobody to bill: nothing is promised', (tester) async {
      await pump(
        tester,
        UnpaidPage(
          money: money,
          students: FakeStudentsAccess(),
          profile: billing(25),
        ),
      );
      expect(find.byKey(const Key('invoicesAhead')), findsNothing);
    });
  });
}
