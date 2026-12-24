import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/home/home_page.dart';
import 'package:mudarris_teacher/features/subscription/billing_banner.dart';
import 'package:mudarris_teacher/features/subscription/billing_labels.dart';
import 'package:mudarris_teacher/features/subscription/subscription_routes.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_billing.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_money.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_registrations.dart';
import '../../support/pump_app.dart';

// Cairo: Saturday 2026-12-05 01:30.
final _now = DateTime.utc(2026, 12, 4, 23, 30);

void main() {
  group('HomeBillingBanner', () {
    Future<void> pump(WidgetTester tester, Widget banner) =>
        tester.pumpWidget(wrapApp(FakeAuthCubit(readyAs('owner')), banner));

    String title(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('bannerTitle'))).data!;

    testWidgets('trial shows the days left with western digits', (
      tester,
    ) async {
      var tapped = 0;
      await pump(
        tester,
        HomeBillingBanner.trial(daysLeft: 5, onAction: () => tapped++),
      );
      expect(title(tester), 'باقي 5 أيام في الفترة التجريبية');
      expect(title(tester), isNot(matches(RegExp('[٠-٩]'))));
      await tester.tap(find.byKey(const Key('bannerAction')));
      expect(tapped, 1);
    });

    test('day phrasing', () {
      expect(daysLeftAr(0), 'آخر يوم النهارده');
      expect(trialDaysLeftAr(0), 'آخر يوم في الفترة التجريبية');
      expect(trialDaysLeftAr(5), 'باقي 5 أيام في الفترة التجريبية');
      expect(daysLeftAr(1), 'باقي يوم');
      expect(daysLeftAr(2), 'باقي يومين');
      expect(daysLeftAr(5), 'باقي 5 أيام');
      expect(daysLeftAr(11), 'باقي 11 يوم');
    });

    testWidgets('past_due offers pay now', (tester) async {
      await pump(tester, HomeBillingBanner.pastDue(onAction: () {}));
      expect(find.text('ادفع دلوقتي'), findsOneWidget);
    });

    testWidgets('suspended: data is safe, plain words, no jargon', (
      tester,
    ) async {
      await pump(tester, HomeBillingBanner.suspended(onAction: () {}));
      final body = tester
          .widget<Text>(find.byKey(const Key('bannerBody')))
          .data!;
      expect(body, contains('بياناتك كلها محفوظة'));
      for (final word in [
        'read-only',
        'readonly',
        'قراءة فقط',
        'محظور',
        'blocked',
      ]) {
        expect(body.toLowerCase(), isNot(contains(word)), reason: word);
      }
    });

    testWidgets('no action means no button (not the owner)', (tester) async {
      await pump(tester, const HomeBillingBanner.pastDue());
      expect(find.byKey(const Key('bannerAction')), findsNothing);
    });
  });

  group('OnboardingChecklistCard', () {
    Future<void> pump(WidgetTester tester, Onboarding o) => tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('owner')),
        OnboardingChecklistCard(onboarding: o),
      ),
    );

    testWidgets('shows X/5 and the five milestones', (tester) async {
      await pump(tester, onboardingOf(2));
      expect(find.text('2/5'), findsOneWidget);
      expect(
        find.byKey(const Key('milestone:attendance_taken')),
        findsOneWidget,
      );
      expect(find.text('أنشئ مجموعة'), findsOneWidget);
    });

    testWidgets('each line, and the button for the next, opens its page', (
      tester,
    ) async {
      final opened = <String>[];
      tallScreen(tester);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('owner')),
          OnboardingChecklistCard(
            onboarding: onboardingOf(2),
            onOpen: opened.add,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('nextMilestone')));
      await tester.tap(find.byKey(const Key('milestone:family_code_shared')));
      expect(opened, ['attendance_taken', 'family_code_shared']);
      expect(
        [
          for (final k in [
            'group_created',
            'students_added',
            'attendance_taken',
            'invoices_issued',
            'family_code_shared',
          ])
            milestoneRoute(k),
        ],
        [
          '/groups/new',
          '/students/import',
          '/more/attendance',
          '/more/unpaid',
          '/more/whatsapp/send?to=codes',
        ],
      );
    });

    testWidgets('hidden when all five are reached', (tester) async {
      await pump(tester, onboardingOf(5));
      expect(find.byKey(const Key('onboardingChecklist')), findsNothing);
    });
  });

  group('HomePage billing strip', () {
    final opened = <String>[];

    Future<void> pump(
      WidgetTester tester, {
      String role = 'owner',
      BillingSummary? summary,
      FakeBillingAccess? billing,
      FakeBillingSummaryAccess? summaries,
    }) async {
      tallScreen(tester);
      opened.clear();
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs(role)),
          HomePage(
            groups: FakeGroupsAccess(const []),
            money: FakeMoneyAccess(initial: const []),
            attendance: FakeAttendanceAccess(),
            registrations: FakeRegistrationsAccess(const []),
            profile: FakeProfileAccess(profileJson()),
            billingSummary: summaries ?? FakeBillingSummaryAccess(summary),
            billing: billing,
            now: () => _now,
            onOpen: opened.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'owner on trial: days left from the Cairo calendar, opens the subscription',
      (tester) async {
        await pump(
          tester,
          summary: summaryOf(
            status: 'trial',
            trialEndsAt: '2026-12-10T10:00:00.000Z',
          ),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('bannerTitle'))).data,
          'باقي 5 أيام في الفترة التجريبية',
        );
        await tester.tap(find.byKey(const Key('bannerAction')));
        expect(opened, [kSubscriptionRoute]);
      },
    );

    testWidgets('while nobody can pay, no day is counted down', (tester) async {
      final summaries = FakeBillingSummaryAccess(
        summaryOf(status: 'trial', trialEndsAt: '2026-12-10T10:00:00.000Z'),
        null,
      );
      // The server never said: nothing is offered before it is known.
      await pump(tester, summaries: summaries);
      expect(find.byType(HomeBillingBanner), findsNothing);
      // It says no, and the phone remembers it for the next time it opens.
      await tester.pumpWidget(const SizedBox());
      final billing = FakeBillingAccess()
        ..onboardingValue = onboardingOf(3, paymentsOpen: false);
      await pump(tester, summaries: summaries, billing: billing);
      expect(find.byType(HomeBillingBanner), findsNothing);
      expect(summaries.open, isFalse);
    });

    testWidgets('payments open: the strip is back with the first answer', (
      tester,
    ) async {
      final summaries = FakeBillingSummaryAccess(
        summaryOf(status: 'trial', trialEndsAt: '2026-12-10T10:00:00.000Z'),
        false,
      );
      await pump(tester, summaries: summaries, billing: FakeBillingAccess());
      expect(find.byKey(const Key('billingBanner:trial')), findsOneWidget);
      expect(summaries.open, isTrue);
    });

    testWidgets('a trial that ends at midnight ends with the day before it', (
      tester,
    ) async {
      // As the server stores it: 00:00 on Dec 7 in Cairo closes Dec 6.
      await pump(
        tester,
        summary: summaryOf(
          status: 'trial',
          trialEndsAt: '2026-12-06T22:00:00.000Z',
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('bannerTitle'))).data,
        'باقي يوم في الفترة التجريبية',
      );
    });

    testWidgets('a trial ending 23:30 UTC counts the next Cairo day', (
      tester,
    ) async {
      // 2026-12-05T23:30Z is already Dec 6 in Cairo: 1 day from Cairo Dec 5.
      await pump(
        tester,
        summary: summaryOf(
          status: 'trial',
          trialEndsAt: '2026-12-05T23:30:00.000Z',
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('bannerTitle'))).data,
        'باقي يوم في الفترة التجريبية',
      );
    });

    testWidgets('an assistant never sees the trial banner or a pay button', (
      tester,
    ) async {
      await pump(
        tester,
        role: 'assistant',
        summary: summaryOf(
          status: 'trial',
          trialEndsAt: '2026-12-10T10:00:00.000Z',
        ),
      );
      expect(find.byKey(const Key('billingBanner:trial')), findsNothing);
    });

    testWidgets(
      'an assistant sees past_due as information without the button',
      (tester) async {
        await pump(
          tester,
          role: 'assistant',
          summary: summaryOf(status: 'past_due'),
        );
        expect(find.byKey(const Key('billingBanner:pastDue')), findsOneWidget);
        expect(find.byKey(const Key('bannerAction')), findsNothing);
      },
    );

    testWidgets('suspended banner for the owner', (tester) async {
      await pump(tester, summary: summaryOf(status: 'suspended'));
      expect(find.byKey(const Key('billingBanner:suspended')), findsOneWidget);
      expect(find.byKey(const Key('bannerAction')), findsOneWidget);
    });

    testWidgets('active: no banner', (tester) async {
      await pump(tester, summary: summaryOf(status: 'active'));
      expect(find.byType(HomeBillingBanner), findsNothing);
    });

    testWidgets('no cached row yet: no banner', (tester) async {
      await pump(tester);
      expect(find.byType(HomeBillingBanner), findsNothing);
    });

    testWidgets('owner sees the checklist with the count', (tester) async {
      await pump(
        tester,
        billing: FakeBillingAccess()..onboardingValue = onboardingOf(3),
      );
      expect(find.text('3/5'), findsOneWidget);
    });

    testWidgets('all five reached hides the checklist', (tester) async {
      await pump(
        tester,
        billing: FakeBillingAccess()..onboardingValue = onboardingOf(5),
      );
      expect(find.byKey(const Key('onboardingChecklist')), findsNothing);
    });

    testWidgets('the checklist is not shown to a non-owner', (tester) async {
      await pump(
        tester,
        role: 'assistant',
        billing: FakeBillingAccess()..onboardingValue = onboardingOf(1),
      );
      expect(find.byKey(const Key('onboardingChecklist')), findsNothing);
    });

    testWidgets('offline: the checklist fails quietly', (tester) async {
      await pump(
        tester,
        billing: FakeBillingAccess()
          ..onboardingError = NetworkException('down'),
      );
      expect(find.byKey(const Key('onboardingChecklist')), findsNothing);
    });
  });
}
