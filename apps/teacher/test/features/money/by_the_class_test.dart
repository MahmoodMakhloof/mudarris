import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/data/repos/attendance_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/features/attendance/scan_page.dart';
import 'package:mudarris_teacher/features/money/class_account.dart';
import 'package:mudarris_teacher/features/money/collect_payment_sheet.dart';
import 'package:mudarris_teacher/features/money/receipt_share.dart';
import 'package:mudarris_teacher/features/students/student_detail_page.dart';
import 'package:mudarris_teacher/features/students/student_tabs.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _s = '00000000-0000-4000-8000-0000000000a1';
const _g = '00000000-0000-4000-8000-0000000000e1';
const _today = '2026-12-04';

/// This month by the class, 50 pounds each: [count] taken, [paid] so far.
InvoiceView month(int count, int paid) {
  final base = invoiceView(
    _s,
    '2026-12',
    net: '${count * 50}.00',
    collected: '$paid.00',
    status: paid >= count * 50 ? 'paid' : 'pending',
  );
  final over = paid - count * 50;
  return InvoiceView(
    row: InvoiceRow.fromJson({
      ...base.row.raw,
      'mode': 'per_session',
      'sessionCount': count,
      'overpaid': '${over > 0 ? over : 0}.00',
    }),
    pendingCollected: Money.zero,
    displayCollected: base.displayCollected,
    displayRemaining: base.displayRemaining,
    overdue: false,
    pendingCount: 0,
    displayNet: base.displayNet,
  );
}

void main() {
  late FakeMoneyAccess money;
  late FakeAttendanceAccess attendance;

  final students = FakeStudentsAccess([
    StudentEntry(
      StudentRow.fromJson(
        studentJson(_s, name: 'أحمد', groupId: _g, parentPhone: '01012345678'),
      ),
      pending: false,
    ),
  ]);

  FakeGroupsAccess groups({int together = 8, String mode = 'per_session'}) =>
      FakeGroupsAccess([
        GroupEntry(
          GroupRow.fromJson({
            ...groupJson(_g),
            'billingMode': mode,
            'pricePerSession': '50.00',
            'sessionsPerPayment': together,
          }),
          pending: false,
        ),
      ]);

  /// [count] classes taken this month, [paid] pounds.
  void account(int count, int paid) {
    final over = paid - count * 50;
    money = FakeMoneyAccess(
      initial: [if (count > 0 || paid > 0) month(count, paid)],
    )..credits = {if (over > 0) _s: Money(over * 100)};
    attendance = FakeAttendanceAccess(
      initial: [
        for (var d = 1; d <= count; d++)
          attendanceEntry(
            _s,
            _g,
            '2026-11-${10 + d}'.replaceFirst('2026-11', '2026-12'),
            AttendanceStatus.present,
          ),
      ],
    );
  }

  group('the payment sheet', () {
    Future<void> open(WidgetTester tester, {int together = 8}) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          Builder(
            builder: (context) => TextButton(
              key: const Key('open'),
              onPressed: () => collectThisMonth(
                context,
                money: money,
                student: students.entries.single.student,
                groups: groups(together: together),
                profile: FakeProfileAccess(),
                attendance: attendance,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
    }

    String typed(WidgetTester tester) => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('amountField')),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text;
    String note(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('payNote'))).data!;

    testWidgets('eight at once are written in, and it says what they buy', (
      tester,
    ) async {
      account(0, 0);
      await open(tester);
      expect(typed(tester), '400');
      expect(note(tester), 'كده مدفوع له 8 حصص جايين، وبتتخصم لوحدها.');
      await tester.tap(find.byKey(const Key('collectConfirm')));
      await tester.pumpAndSettle();
      expect(money.collected.single.amount, '400.00');
    });

    testWidgets('who took two before paying pays them out of his eight', (
      tester,
    ) async {
      account(2, 0);
      await open(tester);
      expect(typed(tester), '400');
      expect(note(tester), 'كده مدفوع له 6 حصص جايين، وبتتخصم لوحدها.');
      // Or only what he owes, in a tap.
      await tester.tap(find.byKey(const Key('fillRemaining')));
      await tester.pump();
      expect(typed(tester), '100');
      expect(note(tester), 'كده مفيش عليه حاجة.');
      await tester.enterText(find.byKey(const Key('amountField')), '50');
      await tester.pump();
      expect(note(tester), 'هيفضل عليه 50 ج.م.');
    });

    testWidgets('one at a time: what he owes, as it always was', (
      tester,
    ) async {
      account(2, 0);
      await open(tester, together: 1);
      expect(typed(tester), '100');
      expect(note(tester), 'كده مفيش عليه حاجة.');
    });
  });

  group('his page', () {
    Future<void> open(
      WidgetTester tester, {
      int together = 8,
      String mode = 'per_session',
      String role = 'owner',
      List<String> perms = const [],
    }) async {
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role, perms)),
          StudentDetailPage(
            students: students,
            studentId: _s,
            tabs: kStudentTabs,
            tab: 'money',
            groups: groups(together: together, mode: mode),
            money: money,
            attendance: attendance,
            profile: FakeProfileAccess(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('opens on the tab it is asked for', (tester) async {
      account(3, 400);
      await open(tester);
      expect(
        DefaultTabController.of(
          tester.element(find.byKey(const Key('collectCurrent'))),
        ).index,
        kStudentTabs.indexWhere((t) => t.id == 'money'),
      );
    });

    testWidgets('the classes he has paid for, above and in his account', (
      tester,
    ) async {
      account(3, 400);
      await open(tester);
      // In the figures over the tabs and in the card under them.
      expect(find.text('مدفوع مقدم'), findsNWidgets(2));
      expect(find.text('5 حصص'), findsNWidgets(2));
      expect(find.text('كل حصة جاية بتتخصم لوحدها'), findsOneWidget);
      // His classes make his invoices.
      expect(find.byKey(const Key('createInvoice')), findsNothing);
    });

    testWidgets('a month paid ahead is said, and can be handed back', (
      tester,
    ) async {
      money = FakeMoneyAccess(
        initial: [
          invoiceView(
            _s,
            '2026-12',
            net: '250.00',
            collected: '250.00',
            status: 'paid',
          ),
        ],
      )..credits = {_s: const Money(25000)};
      attendance = FakeAttendanceAccess();
      await open(tester, mode: 'monthly');
      expect(find.text('مدفوع مقدم'), findsNWidgets(2));
      expect(find.text('250 ج.م'), findsNWidgets(2));
      expect(find.text('هيتخصم لوحده من أول شهر عليه'), findsOneWidget);
      expect(find.byKey(const Key('createInvoice')), findsOneWidget);
      await tester.tap(find.byKey(const Key('refundCredit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('creditBalance')), findsOneWidget);
      await tester.tap(find.byKey(const Key('creditConfirm')));
      await tester.pumpAndSettle();
      expect(money.creditRefunds.single, (
        studentId: _s,
        amount: '250.00',
        note: '',
      ));
    });

    testWidgets(
      'nothing ahead, nothing said; no refund without edit_invoices',
      (tester) async {
        account(2, 100);
        await open(tester, together: 1);
        expect(find.text('إجمالي المتبقي على الطالب'), findsOneWidget);
        expect(find.text('مدفوع مقدم'), findsNothing);
        expect(find.byKey(const Key('refundCredit')), findsNothing);
        await tester.pumpWidget(const SizedBox());

        account(3, 400);
        await open(
          tester,
          role: 'assistant',
          perms: const ['view_students', 'view_invoices', 'view_payments'],
        );
        expect(find.text('مدفوع مقدم'), findsNWidgets(2));
        expect(find.byKey(const Key('refundCredit')), findsNothing);
      },
    );

    testWidgets('less than a class is over: it goes to the next one', (
      tester,
    ) async {
      account(2, 130);
      await open(tester);
      expect(find.text('30 ج.م'), findsOneWidget);
      expect(find.text('هيتخصم لوحده من الحصة الجاية'), findsOneWidget);
    });

    testWidgets('a month that is owed while money waits to be looked at', (
      tester,
    ) async {
      money = FakeMoneyAccess(
        initial: [invoiceView(_s, '2026-12', net: '250.00')],
      )..credits = {_s: const Money(25000)};
      attendance = FakeAttendanceAccess();
      await open(tester, mode: 'monthly');
      expect(find.text('إجمالي المتبقي على الطالب'), findsOneWidget);
      expect(find.text('مدفوع مقدم 250 ج.م'), findsOneWidget);
      expect(find.byKey(const Key('refundCredit')), findsOneWidget);
    });
  });

  group('at the door', () {
    late FakeQrScanner scanner;

    Future<void> scan(WidgetTester tester, {int together = 8}) async {
      tallScreen(tester);
      scanner = FakeQrScanner();
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          ScanPage(
            attendance: attendance,
            resolver: ScanResolver(students),
            scannerFactory: () => scanner,
            students: students,
            groups: groups(together: together),
            money: money,
            profile: FakeProfileAccess(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      scanner.scan('ABCD2345');
      await tester.pumpAndSettle();
      expect(attendance.marked, [(_s, _g, _today, AttendanceStatus.present)]);
    }

    testWidgets('the class he walks into is counted: four are left of five', (
      tester,
    ) async {
      account(3, 400);
      await scan(tester);
      expect(find.text('مدفوع له 4 حصص جايين'), findsOneWidget);
      expect(find.byKey(const Key('collectAtDoor')), findsNothing);
    });

    testWidgets('his last paid class asks for the next eight', (tester) async {
      account(7, 400);
      await scan(tester);
      expect(find.text('دي آخر حصة مدفوعة'), findsOneWidget);
      expect(find.text('8 حصص بـ 400 ج.م'), findsOneWidget);
      await tester.tap(find.byKey(const Key('collectAtDoor')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('collectConfirm')));
      await tester.pumpAndSettle();
      expect(money.collected.single.amount, '400.00');
    });

    testWidgets('one with nothing left owes this class', (tester) async {
      account(8, 400);
      await scan(tester);
      expect(find.text('عليه 50 ج.م'), findsOneWidget);
      expect(find.byKey(const Key('collectAtDoor')), findsOneWidget);
    });

    testWidgets('class by class: he owes this one until he pays it', (
      tester,
    ) async {
      account(2, 100);
      await scan(tester, together: 1);
      expect(find.text('عليه 50 ج.م'), findsOneWidget);
    });
  });

  test('the receipt counts classes, not a month', () {
    final copy = TeacherCopy(TeacherProfileRow.fromJson(profileJson()));
    String text(int count, int paid) => receiptText(
      student: students.entries.single.student,
      month: '2026-12',
      amount: Money.parse('400.00'),
      remaining: Money.zero,
      copy: copy,
      account: ClassAccount(
        one: Money.parse('50.00'),
        together: 8,
        net: Money((paid - count * 50) * 100),
      ),
    );
    expect(text(0, 400), contains('مدفوع له 8 حصص جايين'));
    expect(text(0, 400), isNot(contains('الشهر')));
    expect(text(8, 400), contains('كل اللي عليه مدفوع'));
    expect(text(10, 400), contains('المتبقي: 100 ج.م'));
  });
}
