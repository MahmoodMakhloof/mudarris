import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/features/money/invoice_actions.dart';
import 'package:mudarris_teacher/features/money/invoices_page.dart';
import 'package:mudarris_teacher/features/money/reopen_dialog.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_sync.dart';
import '../../support/pump_app.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
final _inv = invoiceId(_s1, '2026-12');

FakeStudentsAccess roster() =>
    FakeStudentsAccess([studentEntry(_s1, name: 'سلمى')]);

Widget app(
  Widget page, {
  String role = 'owner',
  List<String> perms = const [],
}) => wrapApp(FakeAuthCubit(readyAs(role, perms)), page);

Future<void> openMenu(WidgetTester tester, String action) async {
  await tester.tap(find.byKey(Key('actions:$_inv')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('action:$action')));
  await tester.pumpAndSettle();
}

class _ReopenLauncher extends StatefulWidget {
  const _ReopenLauncher(this.money, {this.canViewPayments = true});

  final MoneyAccess money;
  final bool canViewPayments;

  @override
  State<_ReopenLauncher> createState() => _ReopenLauncherState();
}

class _ReopenLauncherState extends State<_ReopenLauncher> {
  bool? result;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextButton(
        key: const Key('open'),
        onPressed: () async {
          final r = await showReopenDialog(
            context,
            money: widget.money,
            invoiceId: _inv,
            studentName: 'سلمى',
            month: '2026-12',
            canViewPayments: widget.canViewPayments,
          );
          setState(() => result = r);
        },
        child: const Text('open'),
      ),
      if (result != null) Text('result:$result'),
    ],
  );
}

void main() {
  group('reopen dialog', () {
    late FakeMoneyAccess money;

    setUp(() {
      money =
          FakeMoneyAccess(
              initial: [
                invoiceView(
                  _s1,
                  '2026-12',
                  collected: '100.00',
                  pending: '50.00',
                  status: 'partial',
                ),
              ],
            )
            ..seen = const ReopenSeen(
              eventIds: ['e1', 'e2'],
              collected: Money(15000),
            );
    });

    Future<void> open(
      WidgetTester tester, {
      bool canViewPayments = true,
    }) async {
      tallScreen(tester);
      await tester.pumpWidget(
        app(_ReopenLauncher(money, canViewPayments: canViewPayments)),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
    }

    testWidgets('shows what the phone displays and sends the reopen', (
      tester,
    ) async {
      await open(tester);
      expect(find.textContaining('150 ج.م'), findsOneWidget);
      expect(find.text('عدد الدفعات: 2'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('reopenReason')), 'خطأ');
      await tester.tap(find.byKey(const Key('reopenConfirm')));
      await tester.pumpAndSettle();
      expect(money.reopens.single.invoiceId, _inv);
      expect(money.reopens.single.reason, 'خطأ');
      expect(find.byKey(const Key('reopenConfirm')), findsNothing);
      expect(find.text('result:true'), findsOneWidget);
    });

    testWidgets('cancel sends nothing', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('reopenCancel')));
      await tester.pumpAndSettle();
      expect(money.reopens, isEmpty);
      expect(find.text('result:false'), findsOneWidget);
    });

    testWidgets(
      'without view_payments the action is disabled and nothing is built',
      (tester) async {
        // Were the list built, this would throw and show another message.
        money.reopenSeenError = StateError('must not be called');
        await open(tester, canViewPayments: false);
        expect(find.text(kReopenNeedsPayments), findsOneWidget);
        final b = tester.widget<MdButton>(
          find.byKey(const Key('reopenConfirm')),
        );
        expect(b.onPressed, isNull);
        await tester.tap(
          find.byKey(const Key('reopenConfirm')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(money.reopens, isEmpty);
      },
    );

    testWidgets('a seen list that cannot be built disables the reopen', (
      tester,
    ) async {
      money.reopenSeenError = const ReopenUnavailable('مش قادرين نعرض');
      await open(tester);
      expect(find.text('مش قادرين نعرض'), findsOneWidget);
      expect(
        tester
            .widget<MdButton>(find.byKey(const Key('reopenConfirm')))
            .onPressed,
        isNull,
      );
      expect(money.reopens, isEmpty);
    });

    testWidgets('a failed reopen keeps the dialog and says why', (
      tester,
    ) async {
      await open(tester);
      money.actionError = const CollectInputError(
        'reason',
        'السبب أطول من 500 حرف',
      );
      await tester.tap(find.byKey(const Key('reopenConfirm')));
      await tester.pumpAndSettle();
      expect(find.text('السبب أطول من 500 حرف'), findsOneWidget);
      expect(find.byKey(const Key('reopenConfirm')), findsOneWidget);
    });

    testWidgets('a double tap sends one reopen', (tester) async {
      await open(tester);
      money.actionGate = Completer<void>();
      await tester.tap(find.byKey(const Key('reopenConfirm')));
      await tester.pump();
      await tester.tap(
        find.byKey(const Key('reopenConfirm')),
        warnIfMissed: false,
      );
      await tester.pump();
      money.actionGate!.complete();
      await tester.pumpAndSettle();
      expect(money.reopens, hasLength(1));
    });
  });

  group('invoice actions (accounts page)', () {
    late FakeMoneyAccess money;

    Future<void> pump(
      WidgetTester tester, {
      String role = 'owner',
      List<String> perms = const [],
      String collected = '100.00',
      String status = 'partial',
    }) async {
      tallScreen(tester);
      money = FakeMoneyAccess(
        initial: [
          invoiceView(_s1, '2026-12', collected: collected, status: status),
        ],
      )..credits = {_s1: const Money(5000)};
      await tester.pumpWidget(
        app(
          InvoicesPage(
            money: money,
            students: roster(),
            initialMonth: '2026-12',
          ),
          role: role,
          perms: perms,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a cashier (collect only) has no actions menu', (tester) async {
      await pump(
        tester,
        role: 'cashier',
        perms: const ['view_invoices', 'collect_payments'],
      );
      expect(find.byKey(Key('actions:$_inv')), findsNothing);
    });

    testWidgets(
      'edit_invoices without view_payments: reopen is listed but disabled; credit is hidden',
      (tester) async {
        await pump(
          tester,
          role: 'assistant',
          perms: const ['view_invoices', 'edit_invoices'],
        );
        await tester.tap(find.byKey(Key('actions:$_inv')));
        await tester.pumpAndSettle();
        final item = tester.widget<PopupMenuItem<InvoiceAction>>(
          find.byKey(const Key('action:reopen')),
        );
        expect(item.enabled, isFalse);
        expect(find.byKey(const Key('action:applyCredit')), findsNothing);
        expect(find.byKey(const Key('action:cancel')), findsOneWidget);
      },
    );

    testWidgets('an invoice with nothing collected has no reopen', (
      tester,
    ) async {
      await pump(tester, collected: '0.00', status: 'pending');
      await tester.tap(find.byKey(Key('actions:$_inv')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('action:reopen')), findsNothing);
    });

    testWidgets(
      'cancelling an invoice with collected money asks first and warns',
      (tester) async {
        await pump(tester);
        await openMenu(tester, 'cancel');
        expect(find.byKey(const Key('confirmYes')), findsOneWidget);
        expect(find.textContaining('مدفوع منها 100 ج.م'), findsOneWidget);
        await tester.tap(find.byKey(const Key('confirmNo')));
        await tester.pumpAndSettle();
        expect(money.invoiceCalls, isEmpty);
        await openMenu(tester, 'cancel');
        await tester.tap(find.byKey(const Key('confirmYes')));
        await tester.pumpAndSettle();
        expect(money.invoiceCalls.single, 'cancel:$_s1:2026-12:');
        // Queued, not done: the server refuses to cancel a paid invoice.
        expect(find.text('الإلغاء اتسجّل'), findsNothing);
        expect(find.text(kCancelPaidQueuedToast), findsOneWidget);
      },
    );

    testWidgets(
      'cancelling an unpaid invoice also asks, with a plain message',
      (tester) async {
        await pump(tester, collected: '0.00', status: 'pending');
        await openMenu(tester, 'cancel');
        expect(find.textContaining('مدفوعات'), findsNothing);
        await tester.tap(find.byKey(const Key('confirmYes')));
        await tester.pumpAndSettle();
        expect(money.invoiceCalls.single, startsWith('cancel:'));
        expect(find.text('الإلغاء اتسجّل'), findsOneWidget);
      },
    );

    testWidgets('a cancelled invoice offers uncancel only', (tester) async {
      await pump(tester, collected: '0.00', status: 'cancelled');
      await tester.tap(find.byKey(Key('actions:$_inv')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('action:uncancel')), findsOneWidget);
      expect(find.byKey(const Key('action:cancel')), findsNothing);
      expect(find.byKey(const Key('action:adjust')), findsNothing);
      await tester.tap(find.byKey(const Key('action:uncancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(money.invoiceCalls.single, 'uncancel:$_s1:2026-12');
    });

    testWidgets('adjust: Arabic digits and minus, refusals show Arabic text', (
      tester,
    ) async {
      await pump(tester);
      await openMenu(tester, 'adjust');
      // empty
      await tester.tap(find.byKey(const Key('adjustConfirm')));
      await tester.pumpAndSettle();
      expect(find.text(kDeltaInvalidMessage), findsOneWidget);
      // zero
      await tester.enterText(find.byKey(const Key('adjustDelta')), '0');
      await tester.tap(find.byKey(const Key('adjustConfirm')));
      await tester.pumpAndSettle();
      expect(find.text(kAmountZeroMessage), findsOneWidget);
      // no reason
      await tester.enterText(find.byKey(const Key('adjustDelta')), '-٢٥٫٥');
      await tester.tap(find.byKey(const Key('adjustConfirm')));
      await tester.pumpAndSettle();
      expect(find.text('اكتب سبب التعديل'), findsOneWidget);
      expect(money.invoiceCalls, isEmpty);
      await tester.enterText(find.byKey(const Key('adjustReason')), 'خصم');
      await tester.tap(find.byKey(const Key('adjustConfirm')));
      await tester.pumpAndSettle();
      expect(money.invoiceCalls.single, 'adjust:$_s1:2026-12:-25.50:خصم');
      expect(find.byKey(const Key('adjustConfirm')), findsNothing);
    });

    testWidgets(
      'a discount: no minus sign, a usual reason in one tap, and what '
      'the invoice becomes',
      (tester) async {
        await pump(tester);
        await openMenu(tester, 'adjust');
        expect(find.byKey(const Key('adjustAfter')), findsNothing);
        await tester.enterText(find.byKey(const Key('adjustDelta')), '50');
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const Key('adjustAfter'))).data,
          'الفاتورة هتبقى 250 ج.م بدل 300 ج.م',
        );
        await tester.tap(find.byKey(const Key('adjustWhy:خصم خاص')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('adjustConfirm')));
        await tester.pumpAndSettle();
        expect(money.invoiceCalls.single, 'adjust:$_s1:2026-12:-50.00:خصم خاص');
      },
    );

    testWidgets('an extra charge has its own reasons; a discount larger than '
        'the invoice says so', (tester) async {
      await pump(tester);
      await openMenu(tester, 'adjust');
      await tester.enterText(find.byKey(const Key('adjustDelta')), '400');
      await tester.tap(find.byKey(const Key('adjustWhy:خصم خاص')));
      await tester.pumpAndSettle();
      expect(find.text('الخصم أكبر من الفاتورة (300 ج.م)'), findsOneWidget);
      // The reason of a discount does not stay on an extra charge.
      await tester.tap(find.byKey(const Key('adjustMore')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('adjustWhy:خصم خاص')), findsNothing);
      expect(find.text('الفاتورة هتبقى 700 ج.م بدل 300 ج.م'), findsOneWidget);
      await tester.tap(find.byKey(const Key('adjustConfirm')));
      await tester.pumpAndSettle();
      expect(find.text('اكتب هو إيه: ملزمة، كتاب…'), findsOneWidget);
      expect(find.text('هو إيه؟ (ولي الأمر هيقراها)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('adjustWhy:كتاب')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('adjustConfirm')));
      await tester.pumpAndSettle();
      // Under a name the family reads, not as a correction.
      expect(money.invoiceCalls, isEmpty);
      final x = money.extrasAdded.single;
      expect(
        (x.students.single, x.month, x.title, x.amount),
        (_s1, '2026-12', 'كتاب', '400.00'),
      );
    });

    testWidgets('a booklet is named on the invoice and taken off by whoever may '
        'edit it', (tester) async {
      await pump(tester);
      money.views = [
        invoiceView(
          _s1,
          '2026-12',
          net: '360.00',
          collected: '330.00',
          status: 'partial',
          extras: [
            extra('x1', 'ملزمة الباب الأول', '60.00'),
            extra('x2', 'كتاب', '100.00', pending: true),
          ],
        ),
      ];
      money.notify();
      await tester.pumpAndSettle();
      Finder of(String id, String text) => find.descendant(
        of: find.byKey(Key('extra:$id')),
        matching: find.text(text),
      );
      expect(of('x1', 'ملزمة الباب الأول'), findsOneWidget);
      expect(of('x1', '60 ج.م'), findsOneWidget);
      expect(of('x2', 'كتاب (لسه ماتأكدتش)'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('displayNet'))).data,
        'الصافي 460 ج.م',
      );
      await tester.tap(find.byKey(const Key('removeExtra:x1')));
      await tester.pumpAndSettle();
      expect(find.text('تشيل ملزمة الباب الأول؟'), findsOneWidget);
      expect(find.textContaining('هيتخصم لوحده'), findsNothing);
      await tester.tap(find.byKey(const Key('confirmNo')));
      await tester.pumpAndSettle();
      expect(money.extrasRemoved, isEmpty);
      // Without the book 330 is more than the 300 of the month and the booklet: 30 of it is the student's.
      money.views = [
        invoiceView(
          _s1,
          '2026-12',
          net: '360.00',
          collected: '330.00',
          status: 'partial',
          extras: [extra('x1', 'ملزمة الباب الأول', '60.00')],
        ),
      ];
      money.notify();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('removeExtra:x1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('(30 ج.م) هيتخصم لوحده'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(money.extrasRemoved, ['x1']);
    });

    testWidgets(
      'apply credit is offered with a balance and fills the smaller amount',
      (tester) async {
        await pump(tester);
        await openMenu(tester, 'applyCredit');
        expect(find.text('مدفوع مقدم 50 ج.م'), findsOneWidget);
        // remaining is 200, balance 50: the sheet suggests 50
        await tester.tap(find.byKey(const Key('creditConfirm')));
        await tester.pumpAndSettle();
        expect(money.creditApplies.single.amount, '50.00');
        expect(money.creditApplies.single.month, '2026-12');
      },
    );

    testWidgets('no credit balance: no apply credit', (tester) async {
      await pump(tester);
      money
        ..credits = {}
        ..notify();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('actions:$_inv')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('action:applyCredit')), findsNothing);
    });

    testWidgets('a placeholder invoice has no actions', (tester) async {
      tallScreen(tester);
      money = FakeMoneyAccess(
        initial: [
          InvoiceView.placeholder(
            _s1,
            '2026-12',
            pendingCollected: const Money(3000),
            pendingCount: 1,
          ),
        ],
      );
      await tester.pumpWidget(
        app(
          InvoicesPage(
            money: money,
            students: roster(),
            initialMonth: '2026-12',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(Key('actions:$_inv')), findsNothing);
    });
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;
    late FakeMoneyAccess money;

    Future<void> pump(WidgetTester tester, {String role = 'owner'}) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs(role));
      router = buildRouter(auth: auth);
      money =
          FakeMoneyAccess(
              initial: [
                invoiceView(
                  _s1,
                  '2026-12',
                  collected: '100.00',
                  status: 'partial',
                ),
              ],
            )
            ..credits = {_s1: const Money(5000)}
            ..seen = const ReopenSeen(
              eventIds: ['e1'],
              collected: Money(10000),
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

    Future<void> toMoneyTab(WidgetTester tester) async {
      router.go('/students/$_s1');
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(MdSectionTabs),
          matching: find.text('الحسابات'),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'reopen dialog from the student money tab closes on its own context',
      (tester) async {
        await pump(tester);
        await toMoneyTab(tester);
        await openMenu(tester, 'reopen');
        expect(find.byKey(const Key('reopenConfirm')), findsOneWidget);
        await tester.tap(find.byKey(const Key('reopenConfirm')));
        await tester.pumpAndSettle();
        expect(money.reopens.single.invoiceId, _inv);
        expect(find.byKey(const Key('reopenConfirm')), findsNothing);
        expect(location(), '/students/$_s1');
      },
    );

    testWidgets(
      'cancel confirm from the accounts tab closes on its own context',
      (tester) async {
        await pump(tester);
        router.go('/accounts');
        await tester.pumpAndSettle();
        await openMenu(tester, 'cancel');
        await tester.tap(find.byKey(const Key('confirmNo')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('confirmYes')), findsNothing);
        expect(location(), '/accounts');
        await openMenu(tester, 'cancel');
        await tester.tap(find.byKey(const Key('confirmYes')));
        await tester.pumpAndSettle();
        expect(money.invoiceCalls.single, startsWith('cancel:'));
        expect(location(), '/accounts');
      },
    );

    testWidgets('adjust dialog from /more/unpaid closes on its own context', (
      tester,
    ) async {
      await pump(tester);
      router.go('/more/unpaid');
      await tester.pumpAndSettle();
      await openMenu(tester, 'adjust');
      await tester.tap(find.byKey(const Key('adjustMore')));
      await tester.enterText(find.byKey(const Key('adjustDelta')), '10');
      await tester.enterText(find.byKey(const Key('adjustReason')), 'كتاب');
      await tester.tap(find.byKey(const Key('adjustConfirm')));
      await tester.pumpAndSettle();
      expect(money.extrasAdded.single.amount, '10.00');
      expect(find.byKey(const Key('adjustConfirm')), findsNothing);
      expect(location(), '/more/unpaid');
    });

    testWidgets(
      'credit sheet from the student money tab closes on its own context',
      (tester) async {
        await pump(tester);
        await toMoneyTab(tester);
        await openMenu(tester, 'applyCredit');
        await tester.tap(find.byKey(const Key('creditCancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('creditConfirm')), findsNothing);
        expect(money.creditApplies, isEmpty);
        await openMenu(tester, 'applyCredit');
        await tester.tap(find.byKey(const Key('creditConfirm')));
        await tester.pumpAndSettle();
        expect(money.creditApplies, hasLength(1));
        expect(location(), '/students/$_s1');
      },
    );

    testWidgets('create invoice dialog from the student money tab', (
      tester,
    ) async {
      await pump(tester);
      await toMoneyTab(tester);
      await tester.tap(find.byKey(const Key('createInvoice')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('createNextMonth')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('createConfirm')));
      await tester.pumpAndSettle();
      expect(money.invoiceCalls.single, 'create:$_s1:2027-01');
      expect(find.byKey(const Key('createConfirm')), findsNothing);
      expect(location(), '/students/$_s1');
    });

    testWidgets('a viewer without edit_invoices sees no create button', (
      tester,
    ) async {
      tallScreen(tester);
      auth = FakeAuthCubit(
        readyAs('assistant', ['view_students', 'view_invoices']),
      );
      router = buildRouter(auth: auth);
      money = FakeMoneyAccess();
      final sync = FakeSyncAccess()
        ..students = roster()
        ..groups = FakeGroupsAccess()
        ..money = money
        ..profile = FakeProfileAccess(profileJson());
      await tester.pumpWidget(
        TeacherApp(router: router, auth: auth, sync: sync),
      );
      await tester.pumpAndSettle();
      await toMoneyTab(tester);
      expect(find.byKey(const Key('createInvoice')), findsNothing);
    });
  });
}
