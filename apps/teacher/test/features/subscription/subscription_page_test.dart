import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/features/subscription/plans_sheet.dart';
import 'package:mudarris_teacher/features/subscription/subscription_page.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_billing.dart';
import '../../support/pump_app.dart';

void main() {
  late FakeBillingAccess billing;
  late List<(Uri, LaunchMode)> opened;

  Future<void> pump(
    WidgetTester tester, {
    bool owner = true,
    String role = 'owner',
  }) async {
    tallScreen(tester);
    opened = [];
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role)),
        SubscriptionPage(
          billing: billing,
          isOwner: owner,
          open: (url, {required mode}) async {
            opened.add((url, mode));
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() => billing = FakeBillingAccess());

  testWidgets('pull to refresh refetches the subscription', (tester) async {
    await pump(tester);
    final reads = billing.subscriptionReads;
    // The same entry point a pull gesture reaches: the indicator's onRefresh.
    unawaited(
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show(),
    );
    await tester.pumpAndSettle();
    expect(billing.subscriptionReads, greaterThan(reads));
    expect(find.byType(RefreshIndicator), findsOneWidget);
  });

  testWidgets('trial with 0 days left reads as the last trial day', (
    tester,
  ) async {
    billing.info = subscriptionJson(status: 'trial', daysLeft: 0);
    await pump(tester);
    expect(find.text('آخر يوم في الفترة التجريبية'), findsOneWidget);
  });

  testWidgets('shows plan, status, usage bars with tones and the period', (
    tester,
  ) async {
    billing.info = subscriptionJson(students: 96, assistants: 1);
    await pump(tester);
    expect(find.text('باقة أساسي'), findsOneWidget);
    expect(find.text('مفعّل'), findsOneWidget);
    expect(find.text('96 / 120'), findsOneWidget);
    expect(find.byKey(const Key('usageFill:amber')), findsOneWidget);
    expect(
      find.byKey(const Key('usageFill:red')),
      findsOneWidget,
      reason: '1/1 assistants',
    );
    expect(find.byKey(const Key('upgradeButton')), findsOneWidget);
  });

  testWidgets('owner: pick a plan in the sheet starts the external checkout', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('upgradeButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plan:pro')), findsOneWidget);
    await tester.tap(find.byKey(const Key('intervalYear')));
    await tester.pump();
    expect(find.text('3,990 ج.م / سنة'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pick:pro')));
    await tester.pumpAndSettle();
    expect(billing.calls, ['checkout:pro:year']);
    expect(opened.single.$2, LaunchMode.externalApplication);
  });

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('upgradeButton')));
    await tester.pumpAndSettle();
  }

  testWidgets('trial on pro: the Pro button is enabled and buys pro', (
    tester,
  ) async {
    billing.info = subscriptionJson(
      status: 'trial',
      plan: 'pro',
      interval: null,
    );
    await pump(tester);
    await openSheet(tester);
    expect(find.byKey(const Key('pick:pro')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pick:pro')));
    await tester.pumpAndSettle();
    expect(billing.calls, ['checkout:pro:month']);
  });

  testWidgets('past_due on basic can pick basic', (tester) async {
    billing.info = subscriptionJson(status: 'past_due', plan: 'basic');
    await pump(tester);
    await openSheet(tester);
    expect(find.byKey(const Key('pick:basic')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pick:basic')));
    await tester.pumpAndSettle();
    expect(billing.calls, ['checkout:basic:month']);
  });

  testWidgets('active pro monthly hides pro monthly but allows pro yearly', (
    tester,
  ) async {
    billing.info = subscriptionJson(
      status: 'active',
      plan: 'pro',
      interval: 'month',
    );
    await pump(tester);
    await openSheet(tester);
    expect(find.byKey(const Key('pick:pro')), findsNothing);
    expect(find.byKey(const Key('pick:basic')), findsOneWidget);
    await tester.tap(find.byKey(const Key('intervalYear')));
    await tester.pump();
    expect(find.byKey(const Key('pick:pro')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pick:pro')));
    await tester.pumpAndSettle();
    expect(billing.calls, ['checkout:pro:year']);
  });

  testWidgets('a non-owner reads the plan but gets no paying controls', (
    tester,
  ) async {
    billing.info = subscriptionJson(status: 'past_due');
    await pump(tester, owner: false, role: 'assistant');
    expect(find.text('باقة أساسي'), findsOneWidget);
    for (final k in [
      'upgradeButton',
      'renewSamePlan',
      'autoRenewSwitch',
      'cancelButton',
      'paymentsSection',
      'referralCard',
    ]) {
      expect(find.byKey(Key(k)), findsNothing, reason: k);
    }
  });

  testWidgets(
    'offline: cached limits, upgrade disabled with a connectivity hint',
    (tester) async {
      billing.subscriptionError = NetworkException('down');
      billing.cached = summaryOf(
        plan: 'pro',
        maxStudents: 400,
        maxAssistants: 5,
      );
      await pump(tester);
      expect(find.byKey(const Key('offlineNote')), findsOneWidget);
      expect(find.text('حد الطلاب: 400'), findsOneWidget);
      expect(find.text('حد المساعدين: 5'), findsOneWidget);
      final button = tester.widget<MdButton>(
        find.byKey(const Key('upgradeButton')),
      );
      expect(button.onPressed, isNull);
      expect(find.byKey(const Key('offlineHint')), findsOneWidget);
      expect(find.byKey(const Key('referralCard')), findsNothing);
    },
  );

  testWidgets('suspended says the data is safe, in plain words', (
    tester,
  ) async {
    billing.info = subscriptionJson(status: 'suspended');
    await pump(tester);
    final note = tester.widget<Text>(find.byKey(const Key('suspendedNote')));
    expect(note.data, contains('بياناتك كلها محفوظة'));
    expect(find.text('جدّد الاشتراك'), findsOneWidget);
  });

  testWidgets('referral card copies the code and shares through wa.me', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('ABCD12'), findsOneWidget);
    expect(find.text('الشهور اللي كسبتها السنة دي: 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('referralShare')));
    await tester.pump();
    expect(opened.single.$1.host, 'wa.me');
    expect(opened.single.$1.queryParameters['text'], contains('ABCD12'));
  });

  testWidgets('cancel asks first, then cancels at period end', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('cancelButton')));
    await tester.pumpAndSettle();
    expect(billing.calls, isEmpty);
    await tester.tap(find.byKey(const Key('cancelConfirm')));
    await tester.pumpAndSettle();
    expect(billing.calls, ['cancel']);
    expect(find.byKey(const Key('resumeButton')), findsOneWidget);
  });

  test(
    'plan choices fall back to the cached limits when plans are not loaded',
    () {
      final c = planChoices(
        null,
        summaryOf(plan: 'pro', maxStudents: 400, maxAssistants: 5),
      );
      expect(c.single.code, 'pro');
      expect(c.single.maxStudents, 400);
      expect(
        c.single.priceMonth,
        isNull,
        reason: 'no price offline, so no buy button',
      );
    },
  );
}
