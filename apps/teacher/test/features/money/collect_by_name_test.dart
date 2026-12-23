import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/money/invoices_page.dart';
import 'package:mudarris_teacher/features/money/unpaid_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_money.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';

FakeStudentsAccess roster() => FakeStudentsAccess([
  for (final (id, name, phone) in [
    (_s1, 'أحمد علي', '01012345678'),
    (_s2, 'منى سعيد', '01112345678'),
  ])
    StudentEntry(
      StudentRow.fromJson(studentJson(id, name: name, parentPhone: phone)),
      pending: false,
    ),
]);

void main() {
  late FakeMoneyAccess money;

  Finder box(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(TextField),
  );

  group('who is paying? one box on the unpaid page', () {
    Future<void> pump(
      WidgetTester tester, {
      List<InvoiceView>? invoices,
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      money = FakeMoneyAccess(
        initial: invoices ?? [invoiceView(_s1, '2026-12')],
      );
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          UnpaidPage(money: money, students: roster()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a name is found however it is spelled, or by phone', (
      tester,
    ) async {
      await pump(tester);
      for (final q in ['احمد', 'أحمد', '٠١٠١٢']) {
        await tester.enterText(box('unpaidSearch'), q);
        await tester.pumpAndSettle();
        expect(find.text('أحمد علي'), findsOneWidget, reason: q);
        expect(find.text('منى سعيد'), findsNothing, reason: q);
      }
      await tester.tap(find.byKey(const Key('clearSearch')));
      await tester.pumpAndSettle();
      expect(find.text('أحمد علي'), findsOneWidget);
    });

    testWidgets('who owes nothing can still pay, for this month', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('منى سعيد'), findsNothing);
      await tester.enterText(box('unpaidSearch'), 'مني');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('collectFrom:$_s2')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('amountField')),
          matching: find.byType(TextField),
        ),
        '250',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('collectConfirm')));
      await tester.pumpAndSettle();
      final paid = money.collected.single;
      expect(
        (paid.studentId, paid.month, paid.amount),
        (_s2, '2026-12', '250.00'),
      );
    });

    testWidgets('nobody owes: the page says what to do', (tester) async {
      await pump(tester, invoices: const []);
      expect(find.text('محدش عليه فلوس'), findsOneWidget);
      await tester.enterText(box('unpaidSearch'), 'زياد');
      await tester.pumpAndSettle();
      expect(find.text('مفيش طالب بالاسم ده'), findsOneWidget);
    });

    testWidgets('without collect_payments only the invoices are searched', (
      tester,
    ) async {
      await pump(tester, role: 'assistant', perms: const ['view_invoices']);
      await tester.enterText(box('unpaidSearch'), 'منى');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collectFrom:$_s2')), findsNothing);
    });
  });

  testWidgets('the month’s invoices are searched, its totals stay', (
    tester,
  ) async {
    tallScreen(tester);
    money = FakeMoneyAccess(
      initial: [
        invoiceView(_s1, '2026-12', collected: '100.00'),
        invoiceView(_s2, '2026-12', collected: '300.00', status: 'paid'),
      ],
    );
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        InvoicesPage(money: money, students: roster()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('منى سعيد'), findsOneWidget);
    await tester.enterText(box('invoiceSearch'), 'احمد');
    await tester.pumpAndSettle();
    expect(find.text('أحمد علي'), findsOneWidget);
    expect(find.text('منى سعيد'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('totalCollected')),
        matching: find.text('400 ج.م'),
      ),
      findsOneWidget,
    );
  });
}
