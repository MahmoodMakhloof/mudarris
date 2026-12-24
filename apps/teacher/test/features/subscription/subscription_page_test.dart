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

  testWidgets('while nobody can pay: no days, no price, and who to talk to', (
    tester,
  ) async {
    billing.info = subscriptionJson(
      status: 'trial',
      daysLeft: 0,
      paid: false,
      paymentsOpen: false,
    );
    await pump(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('periodNote'))).data,
      kErrorMessagesAr['payments_closed'],
    );
    for (final k in ['upgradeButton', 'renewSamePlan', 'autoRenewRow']) {
      expect(find.byKey(Key(k)), findsNothing, reason: k);
    }
    await tester.tap(find.byKey(const Key('contactButton')));
    expect(opened.single, (
      Uri.parse('https://mudarris.online/contact'),
      LaunchMode.externalApplication,
    ));
    // Who does not pay is not sent to talk about it.
    await pump(tester, owner: false, role: 'assistant');
    expect(find.byKey(const Key('contactButton')), findsNothing);
  });

  testWidgets('shows plan, status, usage bars with tones and the period', (
    tester,
  ) async {
    billing.info = subscriptionJson(students: 96, assistants: 1);
    await pump(tester);
    expect(find.text('باقة أساسي'), findsOneWidget);
    expect(find.text('مفعّل'), findsOneWidget);
    expect(find.text('96/120'), findsOneWidget);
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

  testWidgets(
    'the sheet shows the plans as the admin set them: names, limits, the recommended one',
    (tester) async {
      billing.info = subscriptionJson(plan: 'basic');
      billing.planList = [
        planOf('basic', 'أساسي', '249.00', '2490.00', 150, 0),
        planOf(
          'p1a2b3c4d',
          'أكاديمية',
          '1999.50',
          '19995.00',
          null,
          40,
          recommended: true,
        ),
      ];
      await pump(tester);
      await openSheet(tester);
      expect(find.text('لحد 150 طالب · من غير مساعدين'), findsOneWidget);
      expect(find.text('طلاب من غير حد · 40 مساعد'), findsOneWidget);
      expect(find.text('1,999.50 ج.م / شهر'), findsOneWidget);
      expect(find.text('سنوي (شهرين هدية)'), findsOneWidget);
      expect(find.text('الأنسب لأغلب المدرسين'), findsOneWidget);
      await tester.tap(find.byKey(const Key('pick:p1a2b3c4d')));
      await tester.pumpAndSettle();
      expect(billing.calls, ['checkout:p1a2b3c4d:month']);
    },
  );

  test('the yearly gift is said only when it is the same for every plan', () {
    String? gift(List<(String, String)> prices) => yearlyGiftAr([
      for (final (month, year) in prices)
        PlanChoice.fromInfo(planOf('p', 'باقة', month, year, null, 1)),
    ]);
    expect(gift([('199.00', '1990.00'), ('99.50', '995.00')]), 'شهرين هدية');
    expect(gift([('100.00', '1100.00')]), 'شهر هدية');
    expect(gift([('100.00', '800.00')]), '4 شهور هدية');
    expect(gift([('100.00', '1000.00'), ('100.00', '900.00')]), isNull);
    expect(gift([('100.00', '1150.00')]), isNull);
    expect(gift([('100.00', '1200.00')]), isNull);
    expect(gift(const []), isNull);
  });

  group('renewing the same plan', () {
    final button = find.byKey(const Key('renewSamePlan'));

    testWidgets('a plan off sale is renewed by whoever paid for it', (
      tester,
    ) async {
      billing.info = subscriptionJson(status: 'past_due', plan: 'old');
      await pump(tester);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(billing.calls, ['checkout:old:month']);
    });

    testWidgets('after a trial, only while the plan is on sale', (
      tester,
    ) async {
      for (final (plan, shown) in [('pro', true), ('old', false)]) {
        billing.info = subscriptionJson(
          status: 'suspended',
          plan: plan,
          interval: null,
          paid: false,
        );
        await tester.pumpWidget(const SizedBox());
        await pump(tester);
        expect(button, shown ? findsOneWidget : findsNothing, reason: plan);
        expect(find.byKey(const Key('upgradeButton')), findsOneWidget);
      }
    });
  });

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
