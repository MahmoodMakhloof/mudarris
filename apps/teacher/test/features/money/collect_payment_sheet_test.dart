import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/money/collect_payment_sheet.dart';
import 'package:mudarris_teacher/features/money/invoices_page.dart';
import 'package:mudarris_teacher/features/money/money_labels.dart';
import 'package:mudarris_teacher/features/money/receipt_share.dart';
import 'package:mudarris_teacher/features/money/unpaid_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';
import 'package:mudarris_teacher/features/students/tabs/money_tab.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';

TeacherCopy copy() => TeacherCopy(TeacherProfileRow.fromJson(profileJson()));

FakeStudentsAccess roster() => FakeStudentsAccess([
  studentEntry(_s1, name: 'أحمد', parentPhone: '01012345678'),
  studentEntry(_s2, name: 'منى'),
]);

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

/// A page with one button that opens the collect dialog and records its result.
class _Launcher extends StatefulWidget {
  const _Launcher(this.money, {this.remaining});

  final MoneyAccess money;
  final Money? remaining;

  @override
  State<_Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<_Launcher> {
  CollectedPayment? result;
  bool done = false;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextButton(
        key: const Key('open'),
        onPressed: () async {
          final r = await showCollectPaymentSheet(
            context,
            money: widget.money,
            studentId: _s1,
            studentName: 'أحمد',
            month: '2026-12',
            remaining: widget.remaining,
          );
          setState(() {
            result = r;
            done = true;
          });
        },
        child: const Text('open'),
      ),
      if (done)
        Text(result == null ? 'cancelled' : 'got:${result!.amount.toWire()}'),
    ],
  );
}

void main() {
  group('collect sheet', () {
    late FakeMoneyAccess money;

    Future<void> open(WidgetTester tester, {Money? remaining}) async {
      tallScreen(tester);
      money = FakeMoneyAccess(
        initial: [invoiceView(_s1, '2026-12', net: '300.00')],
      );
      await tester.pumpWidget(app(_Launcher(money, remaining: remaining)));
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(const Key('amountField')), text);
      await tester.pump();
    }

    Future<void> confirm(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('collectConfirm')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Arabic digits and decimal separator collect 250.50 and close',
      (tester) async {
        await open(tester);
        await type(tester, '٢٥٠٫٥٠');
        await confirm(tester);
        expect(money.collected.single.amount, '250.50');
        expect(money.collected.single.month, '2026-12');
        expect(money.collected.single.studentId, _s1);
        expect(money.collected.single.method, PaymentMethod.cash);
        expect(find.byKey(const Key('collectConfirm')), findsNothing);
        expect(find.text('got:250.50'), findsOneWidget);
      },
    );

    testWidgets(
      'zero, above 1000000.00, empty and a decimal comma are refused in the sheet',
      (tester) async {
        await open(tester);
        for (final (typed, message) in [
          ('0', kAmountZeroMessage),
          ('٠٫٠٠', kAmountZeroMessage),
          ('1000000.01', kAmountTooBigMessage),
          ('', kAmountInvalidMessage),
          ('250,50', kAmountInvalidMessage),
          ('abc', kAmountInvalidMessage),
        ]) {
          await type(tester, typed);
          await confirm(tester);
          expect(find.text(message), findsOneWidget, reason: typed);
          expect(money.collected, isEmpty, reason: typed);
          expect(find.byKey(const Key('collectConfirm')), findsOneWidget);
        }
      },
    );

    testWidgets('exactly 1000000.00 is accepted', (tester) async {
      await open(tester);
      await type(tester, '1000000');
      await confirm(tester);
      expect(money.collected.single.amount, '1000000.00');
    });

    testWidgets('typing clears the error; method and note are sent', (
      tester,
    ) async {
      await open(tester);
      await type(tester, '0');
      await confirm(tester);
      expect(find.text(kAmountZeroMessage), findsOneWidget);
      await type(tester, '50');
      expect(find.text(kAmountZeroMessage), findsNothing);
      await tester.tap(find.byKey(const Key('method:instapay')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('noteField')), 'دفعة أولى');
      await confirm(tester);
      expect(money.collected.single.method, PaymentMethod.instapay);
      expect(money.collected.single.note, 'دفعة أولى');
    });

    testWidgets(
      'a second tap while the first is in flight records one payment',
      (tester) async {
        await open(tester);
        money.gate = Completer<void>();
        await type(tester, '100');
        await tester.tap(find.byKey(const Key('collectConfirm')));
        await tester.pump();
        // The button is disabled while busy; hammer it anyway.
        await tester.tap(
          find.byKey(const Key('collectConfirm')),
          warnIfMissed: false,
        );
        await tester.tap(
          find.byKey(const Key('collectConfirm')),
          warnIfMissed: false,
        );
        await tester.pump();
        money.gate!.complete();
        await tester.pumpAndSettle();
        expect(money.collected, hasLength(1));
        expect(find.text('got:100.00'), findsOneWidget);
      },
    );

    testWidgets(
      'a failed save shows a message, keeps the sheet and can be retried',
      (tester) async {
        await open(tester);
        money.collectError = StateError('db');
        await type(tester, '100');
        await confirm(tester);
        expect(find.text('تعذّر حفظ الدفعة. حاول مرة أخرى.'), findsOneWidget);
        expect(find.byKey(const Key('collectConfirm')), findsOneWidget);
        money.collectError = null;
        await confirm(tester);
        expect(money.collected, hasLength(1));
      },
    );

    testWidgets('cancel closes without collecting', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('collectCancel')));
      await tester.pumpAndSettle();
      expect(money.collected, isEmpty);
      expect(find.text('cancelled'), findsOneWidget);
    });

    testWidgets('the whole rest is typed already: one tap collects it', (
      tester,
    ) async {
      await open(tester, remaining: const Money(12475));
      expect(find.text('124.75 ج.م'), findsWidgets);
      await confirm(tester);
      expect(money.collected.single.amount, '124.75');
    });

    testWidgets('typing replaces the rest, and a tap brings it back', (
      tester,
    ) async {
      await open(tester, remaining: const Money(12475));
      await type(tester, '100');
      await tester.tap(find.byKey(const Key('fillRemaining')));
      await tester.pump();
      await confirm(tester);
      expect(money.collected.single.amount, '124.75');
    });

    testWidgets('the month stepper moves the month that is collected for', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('ديسمبر 2026'), findsOneWidget);
      await tester.tap(find.byKey(const Key('prevMonth')));
      await tester.pump();
      expect(find.text('نوفمبر 2026'), findsOneWidget);
      await type(tester, '10');
      await confirm(tester);
      expect(money.collected.single.month, '2026-11');
    });
  });

  group('receipt (wa.me)', () {
    final student = StudentRow.fromJson(
      studentJson(_s1, name: 'أحمد علي', parentPhone: '01012345678'),
    );

    test('goes to 20 + the parent phone without its leading 0', () {
      final uri = receiptUri(
        student: student,
        month: '2026-12',
        amount: const Money(25050),
        remaining: const Money(4950),
        copy: copy(),
      );
      expect(uri!.scheme, 'https');
      expect(uri.host, 'wa.me');
      expect(uri.path, '/201012345678');
      final text = uri.queryParameters['text']!;
      expect(text, contains('أحمد علي'));
      expect(text, contains('ديسمبر 2026'));
      expect(text, contains('250.50 ج.م'));
      expect(text, contains('المتبقي: 49.50 ج.م'));
      expect(text, contains(copy().titleWithName));
    });

    test('a fully paid month says so; Arabic phone digits are canonical', () {
      final s = StudentRow.fromJson(
        studentJson(_s1, name: 'منى', parentPhone: '٠١٠١٢٣٤٥٦٧٨'),
      );
      final uri = receiptUri(
        student: s,
        month: '2026-12',
        amount: const Money(30000),
        remaining: Money.zero,
        copy: copy(),
      );
      expect(uri!.path, '/201012345678');
      expect(uri.queryParameters['text'], contains('تم سداد الشهر بالكامل'));
      expect(uri.queryParameters['text'], isNot(contains('المتبقي')));
    });

    test('a null remaining omits the balance line entirely', () {
      final t = receiptText(
        student: student,
        month: '2026-12',
        amount: const Money(100),
        remaining: null,
        copy: copy(),
      );
      expect(t, isNot(contains('المتبقي')));
      expect(t, isNot(contains('تم سداد')));
    });

    test('C-I1: no student fallback, no contact picker', () {
      Uri? uriOf(Map<String, dynamic> j) => receiptUri(
        student: StudentRow.fromJson(j),
        month: '2026-12',
        amount: const Money(100),
        remaining: Money.zero,
        copy: copy(),
      );
      // Student's own number only: not used for a parent-addressed receipt.
      expect(uriOf(studentJson(_s1, phone: '01199998888')), isNull);
      // No number at all: no link to the picker.
      expect(uriOf(studentJson(_s1)), isNull);
      // A present but invalid guardian number is never rerouted to the student.
      expect(
        uriOf(studentJson(_s1, parentPhone: '123', phone: '01199998888')),
        isNull,
      );
    });

    test(
      'shareReceiptWhatsApp without a guardian number opens nothing',
      () async {
        final seen = <Uri>[];
        final ok = await shareReceiptWhatsApp(
          student: StudentRow.fromJson(studentJson(_s1, phone: '01199998888')),
          month: '2026-12',
          amount: const Money(100),
          remaining: Money.zero,
          copy: copy(),
          launch: (u) async {
            seen.add(u);
            return true;
          },
        );
        expect(ok, isFalse);
        expect(seen, isEmpty);
      },
    );

    test('shareReceiptWhatsApp goes through the injected launcher', () async {
      final seen = <Uri>[];
      final ok = await shareReceiptWhatsApp(
        student: student,
        month: '2026-12',
        amount: const Money(100),
        remaining: Money.zero,
        copy: copy(),
        launch: (u) async {
          seen.add(u);
          return true;
        },
      );
      expect(ok, isTrue);
      expect(seen.single.path, '/201012345678');
    });
  });

  group('student money tab', () {
    StudentTabContext ctx(
      FakeMoneyAccess money, {
      List<Uri>? launched,
      bool launchOk = true,
    }) => StudentTabContext(
      student: StudentRow.fromJson(
        studentJson(_s1, name: 'أحمد', parentPhone: '01012345678'),
      ),
      students: roster(),
      money: money,
      copy: copy(),
      launch: (u) async {
        launched?.add(u);
        return launchOk;
      },
    );

    Widget tab(
      FakeMoneyAccess money, {
      String role = 'owner',
      List<String> perms = const [],
      List<Uri>? launched,
      bool launchOk = true,
    }) => app(
      Builder(
        builder: (c) => moneyTab.builder(
          c,
          ctx(money, launched: launched, launchOk: launchOk),
        ),
      ),
      role: role,
      perms: perms,
    );

    test('is registered once, gated by view_invoices', () {
      expect(moneyTab.id, 'money');
      expect(moneyTab.permission, 'view_invoices');
      expect(kStudentTabs.where((t) => t.id == 'money'), hasLength(1));
    });

    testWidgets('shows the pending overlay and the overdue badge', (
      tester,
    ) async {
      tallScreen(tester);
      final money = FakeMoneyAccess(
        initial: [
          invoiceView(
            _s1,
            '2026-11',
            collected: '100.00',
            pending: '50.00',
            status: 'partial',
            overdue: true,
          ),
        ],
      );
      await tester.pumpWidget(tab(money));
      await tester.pumpAndSettle();
      expect(find.text('المحصّل 150 ج.م'), findsOneWidget);
      expect(find.text('المتبقي 150 ج.م'), findsWidgets);
      expect(find.text(kPendingPaymentLabel), findsOneWidget);
      expect(find.byKey(const Key('pendingNote')), findsOneWidget);
      expect(find.text('متأخر'), findsWidgets);
    });

    testWidgets('collect for the current month, then offer the receipt', (
      tester,
    ) async {
      tallScreen(tester);
      final money = FakeMoneyAccess(
        initial: [invoiceView(_s1, '2026-12', net: '300.00')],
      );
      final launched = <Uri>[];
      await tester.pumpWidget(tab(money, launched: launched));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('collectCurrent')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('amountField')), '٢٠٠');
      await tester.tap(find.byKey(const Key('collectConfirm')));
      await tester.pumpAndSettle();
      expect(money.collected.single.month, '2026-12');
      expect(money.collected.single.amount, '200.00');
      // The overlay shows at once.
      expect(find.text('المحصّل 200 ج.م'), findsOneWidget);
      await tester.tap(find.text('إرسال إيصال'));
      await tester.pumpAndSettle();
      final uri = launched.single;
      expect(uri.path, '/201012345678');
      // The balance is read back from the invoice, not subtracted twice.
      expect(uri.queryParameters['text'], contains('المتبقي: 100 ج.م'));
    });

    testWidgets(
      'N2: a failed launch shows the launch error, not the missing-phone one',
      (tester) async {
        tallScreen(tester);
        final money = FakeMoneyAccess(
          initial: [invoiceView(_s1, '2026-12', net: '300.00')],
        );
        await tester.pumpWidget(tab(money, launchOk: false));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('collectCurrent')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('amountField')), '٢٠٠');
        await tester.tap(find.byKey(const Key('collectConfirm')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('إرسال إيصال'));
        await tester.pumpAndSettle();
        expect(find.textContaining('مفيش رقم ولي أمر'), findsNothing);
        expect(find.textContaining('واتساب'), findsWidgets);
        expect(find.byType(SnackBar), findsOneWidget);
      },
    );

    testWidgets(
      'C-I1: without send_whatsapp the receipt action is not offered',
      (tester) async {
        tallScreen(tester);
        final money = FakeMoneyAccess(
          initial: [invoiceView(_s1, '2026-12', net: '300.00')],
        );
        await tester.pumpWidget(
          tab(
            money,
            role: 'cashier',
            perms: const ['view_students', 'view_invoices', 'collect_payments'],
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('collectCurrent')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('amountField')), '100');
        await tester.tap(find.byKey(const Key('collectConfirm')));
        await tester.pumpAndSettle();
        expect(money.collected, hasLength(1));
        expect(find.text('إرسال إيصال'), findsNothing);
      },
    );

    Future<String> receiptAfterCollect(
      WidgetTester tester,
      FakeMoneyAccess money,
      String amount,
    ) async {
      tallScreen(tester);
      final launched = <Uri>[];
      await tester.pumpWidget(tab(money, launched: launched));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('collectCurrent')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('amountField')), amount);
      await tester.tap(find.byKey(const Key('collectConfirm')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('إرسال إيصال'));
      await tester.pumpAndSettle();
      return launched.single.queryParameters['text']!;
    }

    testWidgets('receipt of a placeholder invoice has no balance line', (
      tester,
    ) async {
      final money = FakeMoneyAccess(
        initial: [InvoiceView.placeholder(_s1, '2026-12')],
      );
      final text = await receiptAfterCollect(tester, money, '100');
      expect(text, contains('100 ج.م'));
      expect(text, isNot(contains('المتبقي')));
      expect(text, isNot(contains('تم سداد')));
    });

    testWidgets('receipt after a failed invoice read has no balance line', (
      tester,
    ) async {
      final money = FakeMoneyAccess(
        initial: [invoiceView(_s1, '2026-12', net: '300.00')],
      )..invoicesError = StateError('db');
      final text = await receiptAfterCollect(tester, money, '100');
      expect(text, isNot(contains('المتبقي')));
      expect(text, isNot(contains('تم سداد')));
    });

    testWidgets(
      'receipt of a real invoice with nothing left says paid in full',
      (tester) async {
        final money = FakeMoneyAccess(
          initial: [invoiceView(_s1, '2026-12', net: '300.00')],
        );
        final text = await receiptAfterCollect(tester, money, '300');
        expect(text, contains('تم سداد الشهر بالكامل'));
      },
    );

    testWidgets(
      'without collect_payments there is no collect action (fails closed)',
      (tester) async {
        tallScreen(tester);
        final money = FakeMoneyAccess(initial: [invoiceView(_s1, '2026-12')]);
        await tester.pumpWidget(
          tab(money, role: 'assistant', perms: const ['view_invoices']),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('studentOwed')), findsOneWidget);
        expect(find.byKey(const Key('collectCurrent')), findsNothing);
        expect(
          find.byKey(Key('collect:${invoiceId(_s1, '2026-12')}')),
          findsNothing,
        );
      },
    );

    testWidgets('without view_invoices nothing is shown', (tester) async {
      tallScreen(tester);
      final money = FakeMoneyAccess(initial: [invoiceView(_s1, '2026-12')]);
      await tester.pumpWidget(
        tab(money, role: 'cashier', perms: const ['collect_payments']),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('studentOwed')), findsNothing);
      expect(find.byKey(const Key('collectCurrent')), findsNothing);
    });
  });

  group('invoices page', () {
    late FakeMoneyAccess money;

    Future<void> open(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      money = FakeMoneyAccess(
        initial: [
          invoiceView(_s1, '2026-12', net: '300.00', pending: '100.00'),
          invoiceView(
            _s2,
            '2026-12',
            net: '300.00',
            collected: '300.00',
            status: 'paid',
          ),
          invoiceView(
            _s1,
            '2026-11',
            net: '300.00',
            status: 'partial',
            collected: '50.00',
            overdue: true,
          ),
        ],
      );
      await tester.pumpWidget(
        app(
          InvoicesPage(money: money, students: roster(), onOpenUnpaid: () {}),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists the month, shows the overlay and the totals', (
      tester,
    ) async {
      await open(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('monthLabel'))).data,
        'ديسمبر 2026',
      );
      expect(find.text('أحمد'), findsOneWidget);
      expect(find.text('منى'), findsOneWidget);
      expect(find.text('المحصّل 100 ج.م'), findsOneWidget);
      expect(find.byKey(const Key('pendingNote')), findsOneWidget);
      // 100 pending + 300 paid; 200 left on the first invoice.
      expect(
        find.descendant(
          of: find.byKey(const Key('totalCollected')),
          matching: find.text('400 ج.م'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('totalRemaining')),
          matching: find.text('200 ج.م'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('filter and month stepper', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('filter:paid')));
      await tester.pumpAndSettle();
      expect(find.text('منى'), findsOneWidget);
      expect(find.text('أحمد'), findsNothing);
      expect(
        find.byKey(Key('collect:${invoiceId(_s2, '2026-12')}')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('filter:all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('prevMonth')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('monthLabel'))).data,
        'نوفمبر 2026',
      );
      expect(find.text('متأخر'), findsOneWidget);
    });

    testWidgets('collect from a card', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(Key('collect:${invoiceId(_s1, '2026-12')}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collectStudent')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('amountField')), '25.5');
      await tester.tap(find.byKey(const Key('collectConfirm')));
      await tester.pumpAndSettle();
      expect(money.collected.single.studentId, _s1);
      expect(money.collected.single.amount, '25.50');
    });

    testWidgets('a viewer sees invoices but no collect buttons', (
      tester,
    ) async {
      await open(tester, role: 'assistant', perms: const ['view_invoices']);
      expect(find.text('أحمد'), findsOneWidget);
      expect(
        find.byKey(Key('collect:${invoiceId(_s1, '2026-12')}')),
        findsNothing,
      );
    });

    testWidgets('without view_invoices the page is closed', (tester) async {
      await open(tester, role: 'cashier', perms: const ['collect_payments']);
      expect(find.text('غير متاح'), findsOneWidget);
      expect(find.text('أحمد'), findsNothing);
    });
  });

  group('unpaid page', () {
    late FakeMoneyAccess money;

    Future<void> open(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      money = FakeMoneyAccess(
        initial: [
          invoiceView(
            _s1,
            '2026-11',
            net: '300.00',
            overdue: true,
            status: 'pending',
          ),
          invoiceView(
            _s2,
            '2026-12',
            net: '500.00',
            collected: '100.00',
            status: 'partial',
          ),
          // Fully covered by a pending payment: nothing left to chase.
          invoiceView(_s2, '2026-10', net: '200.00', pending: '200.00'),
          invoiceView(
            _s1,
            '2026-09',
            net: '300.00',
            collected: '300.00',
            status: 'paid',
          ),
        ],
      );
      await tester.pumpWidget(
        app(
          UnpaidPage(money: money, students: roster()),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('totals what is still owed after pending payments', (
      tester,
    ) async {
      await open(tester);
      // 300 (s1 Nov) + 400 (s2 Dec); the covered and the paid invoices are out.
      expect(
        find.descendant(
          of: find.byKey(const Key('unpaidTotal')),
          matching: find.text('700 ج.م'),
        ),
        findsOneWidget,
      );
      expect(find.text('2 فاتورة'), findsOneWidget);
    });

    testWidgets('overdue only, search and sort', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('scope:overdue')));
      await tester.pumpAndSettle();
      expect(find.text('أحمد'), findsOneWidget);
      expect(find.text('منى'), findsNothing);
      await tester.tap(find.byKey(const Key('scope:overdue')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('unpaidSearch')), 'منى');
      await tester.pumpAndSettle();
      expect(
        find.byKey(Key('collect:${invoiceId(_s2, '2026-12')}')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('collect:${invoiceId(_s1, '2026-11')}')),
        findsNothing,
      );
    });

    testWidgets('viewer: no collect; no permission: closed', (tester) async {
      await open(tester, role: 'assistant', perms: const ['view_invoices']);
      expect(
        find.byKey(Key('collect:${invoiceId(_s1, '2026-11')}')),
        findsNothing,
      );
      await open(tester, role: 'cashier', perms: const ['collect_payments']);
      expect(find.text('غير متاح'), findsOneWidget);
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeMoneyAccess money;

    Future<void> pump(WidgetTester tester, AuthReady s) async {
      tallScreen(tester);
      auth = FakeAuthCubit(s);
      router = buildRouter(auth: auth);
      money = FakeMoneyAccess(
        initial: [invoiceView(_s1, '2026-12', net: '300.00')],
      );
      final sync = FakeSyncAccess()
        ..students = roster()
        ..groups = FakeGroupsAccess()
        ..money = money
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
    }

    String location() =>
        router.routerDelegate.currentConfiguration.uri.toString();

    testWidgets(
      'the collect dialog from /more/unpaid closes on its own context',
      (tester) async {
        await pump(tester, readyAs('owner'));
        router.go('/more/unpaid');
        await tester.pumpAndSettle();
        expect(location(), '/more/unpaid');
        await tester.tap(
          find.byKey(Key('collect:${invoiceId(_s1, '2026-12')}')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('collectConfirm')), findsOneWidget);
        await tester.enterText(find.byKey(const Key('amountField')), '٧٥');
        await tester.tap(find.byKey(const Key('collectConfirm')));
        await tester.pumpAndSettle();
        expect(money.collected.single.amount, '75.00');
        // The dialog is gone, the page (and its route) is still there.
        expect(find.byKey(const Key('collectConfirm')), findsNothing);
        expect(location(), '/more/unpaid');
        expect(find.byKey(const Key('unpaidTotal')), findsOneWidget);
      },
    );

    testWidgets(
      'cancelling the dialog from the student money tab keeps the page',
      (tester) async {
        await pump(tester, readyAs('owner'));
        router.go('/students/$_s1');
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(MdSectionTabs),
            matching: find.text('الحسابات'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('collectCurrent')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('collectConfirm')), findsOneWidget);
        await tester.tap(find.byKey(const Key('collectCancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('collectConfirm')), findsNothing);
        expect(money.collected, isEmpty);
        expect(location(), '/students/$_s1');
      },
    );

    testWidgets(
      'the accounts tab shows the invoices and opens the unpaid page',
      (tester) async {
        await pump(tester, readyAs('owner'));
        router.go('/accounts');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('monthLabel')), findsOneWidget);
        await tester.tap(find.byKey(const Key('openUnpaid')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('unpaidTotal')), findsOneWidget);
      },
    );
  });
}
