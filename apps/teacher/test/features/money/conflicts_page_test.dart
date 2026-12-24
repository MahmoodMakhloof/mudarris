import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';
import 'package:mudarris_teacher/features/money/conflicts_page.dart';

import '../../data/repos/money_repository_test.dart' show invoiceJson;
import '../../data/sync/harness.dart';
import '../../support/fake_auth_cubit.dart';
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
  MoneyAccess money, {
  String role = 'owner',
  List<String> perms = const [],
  ValueChanged<String>? onOpenAccount,
}) => wrapApp(
  FakeAuthCubit(readyAs(role, perms)),
  ConflictsPage(money: money, students: roster(), onOpenAccount: onOpenAccount),
);

void main() {
  late FakeMoneyAccess money;

  setUp(() {
    money = FakeMoneyAccess()
      ..credits = {_s1: const Money(5000)}
      ..conflicts = [
        conflictRow(_s1, n: 1),
        conflictRow(_s1, n: 2, kind: 'voided_payment', amount: '75.00'),
        conflictRow(_s1, n: 3, kind: 'credit_overdrawn', amount: '10.00'),
      ];
  });

  group('conflicts page', () {
    testWidgets('each kind shows its amount and its own actions', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(app(money));
      await tester.pumpAndSettle();
      final over = conflictRow(_s1, n: 1).id;
      final voided = conflictRow(_s1, n: 2).id;
      final overdrawn = conflictRow(_s1, n: 3).id;
      expect(find.text('50 ج.م'), findsOneWidget);
      expect(find.text('75 ج.م'), findsOneWidget);
      // overpayment: acknowledge + refund
      expect(find.byKey(Key('ack:$over')), findsOneWidget);
      expect(find.byKey(Key('refund:$over')), findsOneWidget);
      expect(find.byKey(Key('restore:$over')), findsNothing);
      // voided payment: acknowledge + restore
      expect(find.byKey(Key('ack:$voided')), findsOneWidget);
      expect(find.byKey(Key('restore:$voided')), findsOneWidget);
      expect(find.byKey(Key('refund:$voided')), findsNothing);
      // credit overdrawn: acknowledge only
      expect(find.byKey(Key('ack:$overdrawn')), findsOneWidget);
      expect(find.byKey(Key('refund:$overdrawn')), findsNothing);
      expect(find.byKey(Key('restore:$overdrawn')), findsNothing);
    });

    testWidgets('written twice by mistake: his account is a tap away', (
      tester,
    ) async {
      tallScreen(tester);
      final opened = <String>[];
      await tester.pumpWidget(app(money, onOpenAccount: opened.add));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('الغي المدفوع وسجّله مرة واحدة'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(Key('account:${conflictRow(_s1, n: 1).id}')));
      expect(opened, [_s1]);
      // A payment that was undone is put back from its own card.
      expect(
        find.byKey(Key('account:${conflictRow(_s1, n: 2).id}')),
        findsNothing,
      );
      // Who may not see students is not sent to one.
      await tester.pumpWidget(
        app(
          money,
          role: 'cashier',
          perms: const ['view_payments'],
          onOpenAccount: opened.add,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('افتح الحساب'), findsNothing);
    });

    testWidgets('no open conflicts says so', (tester) async {
      tallScreen(tester);
      money.conflicts = [];
      await tester.pumpWidget(app(money));
      await tester.pumpAndSettle();
      expect(find.text('مفيش دفعات محتاجة مراجعة'), findsOneWidget);
    });

    testWidgets('acknowledge asks first; cancelling sends nothing', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(app(money));
      await tester.pumpAndSettle();
      final over = conflictRow(_s1, n: 1).id;
      await tester.tap(find.byKey(Key('ack:$over')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirmYes')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirmNo')));
      await tester.pumpAndSettle();
      expect(money.resolutions, isEmpty);
      await tester.tap(find.byKey(Key('ack:$over')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(money.resolutions.single.id, over);
      expect(money.resolutions.single.action, ConflictAction.acknowledge);
      expect(find.byKey(Key('ack:$over')), findsNothing);
    });

    testWidgets('restore sends restore_payment', (tester) async {
      tallScreen(tester);
      await tester.pumpWidget(app(money));
      await tester.pumpAndSettle();
      final voided = conflictRow(_s1, n: 2).id;
      await tester.tap(find.byKey(Key('restore:$voided')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(money.resolutions.single.action, ConflictAction.restorePayment);
    });

    testWidgets('refund opens the credit sheet pre-filled with the excess', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(app(money));
      await tester.pumpAndSettle();
      final over = conflictRow(_s1, n: 1).id;
      await tester.tap(find.byKey(Key('refund:$over')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const Key('creditAmount')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        '50',
      );
      await tester.tap(find.byKey(const Key('creditConfirm')));
      await tester.pumpAndSettle();
      expect(money.creditRefunds.single.studentId, _s1);
      expect(money.creditRefunds.single.amount, '50.00');
    });

    testWidgets('a refund is capped at the credit the student has', (
      tester,
    ) async {
      tallScreen(tester);
      money.credits = {_s1: const Money(2000)};
      await tester.pumpWidget(app(money));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('refund:${conflictRow(_s1, n: 1).id}')));
      await tester.pumpAndSettle();
      expect(find.text('مدفوع مقدم 20 ج.م'), findsOneWidget);
      await tester.tap(find.byKey(const Key('creditConfirm')));
      await tester.pumpAndSettle();
      expect(money.creditRefunds.single.amount, '20.00');
    });

    testWidgets('with no credit left refund is disabled', (tester) async {
      tallScreen(tester);
      money.credits = {};
      await tester.pumpWidget(app(money));
      await tester.pumpAndSettle();
      final b = tester.widget<MdButton>(
        find.byKey(Key('refund:${conflictRow(_s1, n: 1).id}')),
      );
      expect(b.onPressed, isNull);
    });

    testWidgets('a failed resolve keeps the card and tells the teacher', (
      tester,
    ) async {
      tallScreen(tester);
      money.actionError = StateError('db');
      await tester.pumpWidget(app(money));
      await tester.pumpAndSettle();
      final over = conflictRow(_s1, n: 1).id;
      await tester.tap(find.byKey(Key('ack:$over')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmYes')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('ack:$over')), findsOneWidget);
      expect(find.text('العملية متمتش. جرّب تاني.'), findsOneWidget);
    });

    testWidgets('without view_payments the page is closed (fail closed)', (
      tester,
    ) async {
      tallScreen(tester);
      await tester.pumpWidget(
        app(money, role: 'assistant', perms: const ['edit_invoices']),
      );
      await tester.pumpAndSettle();
      expect(find.text('مش متاح ليك'), findsOneWidget);
      expect(find.text('50 ج.م'), findsNothing);
    });

    testWidgets(
      'without edit_invoices the conflicts show but have no actions',
      (tester) async {
        tallScreen(tester);
        await tester.pumpWidget(
          app(money, role: 'assistant', perms: const ['view_payments']),
        );
        await tester.pumpAndSettle();
        expect(find.text('50 ج.م'), findsOneWidget);
        expect(find.byType(MdButton), findsNothing);
      },
    );
  });

  group('two devices over the real repository', () {
    testWidgets(
      'each collects 100.00 on a net of 150.00: one overpayment of 50.00 with acknowledge and refund',
      (tester) async {
        tallScreen(tester);
        late Harness a;
        late Harness b;
        late MoneyRepository repoA;
        late String sid;
        await tester.runAsync(() async {
          final fake = FakeApi();
          a = await Harness.create(fake: fake, specs: kCommandSpecs);
          b = await Harness.create(fake: fake, specs: kCommandSpecs);
          sid = newId();
          fake.seedEntity('students', {'id': sid, 'name': 'سلمى'});
          fake.seedEntity(
            'invoices',
            invoiceJson(sid, '2026-12', net: '150.00'),
          );
          MoneyRepository mk(Harness h) => MoneyRepository(
            db: h.db,
            outbox: h.outbox,
            profile: FakeProfileAccess(profileJson()),
            now: () => h.fake.now,
          );
          repoA = mk(a);
          final repoB = mk(b);
          final ap = FeedApplier(db: a.db, api: a.api, outbox: a.outbox);
          final bp = FeedApplier(db: b.db, api: b.api, outbox: b.outbox);
          await ap.pullAll();
          await bp.pullAll();
          await repoA.collect(studentId: sid, month: '2026-12', amount: '100');
          await repoB.collect(studentId: sid, month: '2026-12', amount: '100');
          await a.engine.flush();
          await b.engine.flush();
          await ap.pullAll();
          await bp.pullAll();
        });
        addTearDown(() async {
          await a.db.close();
          await b.db.close();
        });

        await tester.pumpWidget(
          wrapApp(
            FakeAuthCubit(readyAs('owner')),
            ConflictsPage(
              money: repoA,
              students: FakeStudentsAccess([studentEntry(sid, name: 'سلمى')]),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('مدفوع زيادة'), findsOneWidget);
        expect(find.text('50 ج.م'), findsOneWidget);
        final c = (await tester.runAsync(() => repoA.watchConflicts().first))!;
        expect(c, hasLength(1));
        expect(find.byKey(Key('ack:${c.single.id}')), findsOneWidget);
        expect(find.byKey(Key('refund:${c.single.id}')), findsOneWidget);
      },
    );
  });

  group('under the real router shell', () {
    late FakeAuthCubit auth;
    late GoRouter router;

    Future<void> pump(WidgetTester tester) async {
      tallScreen(tester);
      auth = FakeAuthCubit(readyAs('owner'));
      router = buildRouter(auth: auth);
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
      'unpaid page links to conflicts; the acknowledge dialog closes on its own context',
      (tester) async {
        await pump(tester);
        router.go('/more/unpaid');
        await tester.pumpAndSettle();
        expect(find.text('دفعات للمراجعة (3)'), findsOneWidget);
        await tester.tap(find.byKey(const Key('openConflicts')));
        await tester.pumpAndSettle();
        expect(find.byType(ConflictsPage), findsOneWidget);
        final over = conflictRow(_s1, n: 1).id;
        await tester.tap(find.byKey(Key('ack:$over')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('confirmYes')), findsOneWidget);
        await tester.tap(find.byKey(const Key('confirmYes')));
        await tester.pumpAndSettle();
        expect(money.resolutions.single.id, over);
        expect(find.byKey(const Key('confirmYes')), findsNothing);
        expect(find.byType(ConflictsPage), findsOneWidget);
        expect(find.byKey(Key('ack:$over')), findsNothing);
      },
    );

    testWidgets('the refund sheet closes on its own context', (tester) async {
      await pump(tester);
      router.go('/more/unpaid/conflicts');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('refund:${conflictRow(_s1, n: 1).id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('creditCancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('creditConfirm')), findsNothing);
      expect(money.creditRefunds, isEmpty);
      expect(location(), '/more/unpaid/conflicts');
    });
  });
}
