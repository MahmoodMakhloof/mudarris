import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/subscription/subscription_cubit.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../support/fake_billing.dart';

void main() {
  late FakeBillingAccess billing;
  late List<(Uri, LaunchMode)> opened;
  bool openResult = true;

  SubscriptionCubit make({bool owner = true}) => SubscriptionCubit(
    billing,
    (url, {required mode}) async {
      opened.add((url, mode));
      return openResult;
    },
    isOwner: owner,
    repollDelays: const [Duration.zero, Duration.zero, Duration.zero],
  );

  setUp(() {
    billing = FakeBillingAccess();
    opened = [];
    openResult = true;
  });

  test('online: ready with the live info, not offline, plans loaded', () async {
    final c = make();
    await c.load();
    final s = c.state as SubscriptionReady;
    expect(s.offline, isFalse);
    expect(s.info!.usage.students, 10);
    expect(s.plans, hasLength(3));
  });

  test(
    'offline: ready from the cached feed row, flagged offline, no info',
    () async {
      billing.subscriptionError = NetworkException('down');
      billing.cached = summaryOf(
        plan: 'pro',
        maxStudents: 400,
        maxAssistants: 5,
      );
      final c = make();
      await c.load();
      final s = c.state as SubscriptionReady;
      expect(s.offline, isTrue);
      expect(s.info, isNull);
      expect(s.summary!.planCode, 'pro');
      expect(s.summary!.maxStudents, 400);
    },
  );

  test(
    'offline with no cached row is an error with the offline line',
    () async {
      billing.subscriptionError = NetworkException('down');
      final c = make();
      await c.load();
      expect((c.state as SubscriptionError).message, 'يتطلب اتصالاً بالإنترنت');
    },
  );

  test(
    'a server refusal (not a network failure) is an error, not offline',
    () async {
      billing.subscriptionError = const ApiException(
        status: 500,
        code: 'internal',
        message: 'x',
      );
      billing.cached = summaryOf();
      final c = make();
      await c.load();
      expect(c.state, isA<SubscriptionError>());
    },
  );

  test(
    'checkout opens the url in the external browser and refetches on resume',
    () async {
      final c = make();
      await c.load();
      final reads = billing.subscriptionReads;
      await c.checkout('pro', 'year');
      expect(billing.calls, ['checkout:pro:year']);
      expect(opened.single.$1, Uri.parse('https://pay.example.test/c/1'));
      expect(opened.single.$2, LaunchMode.externalApplication);
      expect(
        billing.subscriptionReads,
        reads,
        reason: 'no refetch before return',
      );

      billing.info = subscriptionJson(status: 'active', plan: 'pro');
      await c.onResumed();
      expect(billing.subscriptionReads, reads + 1);
      expect((c.state as SubscriptionReady).info!.planCode, 'pro');

      await c.onResumed();
      expect(
        billing.subscriptionReads,
        reads + 1,
        reason: 'only once per checkout',
      );
    },
  );

  test('isOwner defaults to false (fail closed)', () async {
    final c = SubscriptionCubit(billing, (url, {required mode}) async => true);
    await c.load();
    await c.checkout('pro', 'month');
    expect(billing.calls, isEmpty);
  });

  test(
    'after checkout, resume re-polls until the status or period changes',
    () async {
      final c = make();
      await c.load();
      await c.checkout('pro', 'month');
      final reads = billing.subscriptionReads;
      // the webhook has not landed yet: nothing changes -> the first read plus 3 re-polls
      await c.onResumed();
      expect(billing.subscriptionReads, reads + 4);

      await c.checkout('pro', 'month');
      final reads2 = billing.subscriptionReads;
      var n = 0;
      billing.onRead = () {
        if (++n == 2) {
        billing.info = subscriptionJson(status: 'active', plan: 'pro');
      }
      };
      await c.onResumed();
      expect(
        billing.subscriptionReads,
        reads2 + 2,
        reason: 'stops once the plan changed',
      );
      expect((c.state as SubscriptionReady).info!.planCode, 'pro');
    },
  );

  test(
    'every load bumps refreshTick so payments and referral refetch',
    () async {
      final c = make();
      await c.load();
      final t1 = (c.state as SubscriptionReady).refreshTick;
      await c.refresh();
      expect((c.state as SubscriptionReady).refreshTick, greaterThan(t1));
    },
  );

  test('resume without a checkout does not refetch', () async {
    final c = make();
    await c.load();
    final reads = billing.subscriptionReads;
    await c.onResumed();
    expect(billing.subscriptionReads, reads);
  });

  test(
    'a browser that cannot open leaves a notice and no refetch on resume',
    () async {
      openResult = false;
      final c = make();
      await c.load();
      final reads = billing.subscriptionReads;
      await c.checkout('pro', 'month');
      expect((c.state as SubscriptionReady).notice, isNotNull);
      await c.onResumed();
      expect(billing.subscriptionReads, reads);
    },
  );

  test(
    'a non-owner cannot start checkout or change renewal (fail closed)',
    () async {
      final c = make(owner: false);
      await c.load();
      await c.checkout('pro', 'month');
      await c.setAutoRenew(true);
      await c.cancelRenewal();
      expect(billing.calls, isEmpty);
      expect(opened, isEmpty);
    },
  );

  test('offline blocks checkout', () async {
    billing.subscriptionError = NetworkException('down');
    billing.cached = summaryOf();
    final c = make();
    await c.load();
    await c.checkout('pro', 'month');
    expect(billing.calls, isEmpty);
  });

  test('a checkout refusal shows its Arabic message', () async {
    billing.checkoutError = const ApiException(
      status: 403,
      code: 'forbidden',
      message: 'x',
    );
    final c = make();
    await c.load();
    await c.checkout('pro', 'month');
    expect((c.state as SubscriptionReady).notice, errorMessageAr('forbidden'));
    expect(opened, isEmpty);
  });

  test('auto-renew, cancel and resume call the API and reload', () async {
    final c = make();
    await c.load();
    await c.setAutoRenew(true);
    expect((c.state as SubscriptionReady).info!.autoRenew, isTrue);
    await c.cancelRenewal();
    expect((c.state as SubscriptionReady).info!.cancelAtPeriodEnd, isTrue);
    await c.resumeRenewal();
    expect((c.state as SubscriptionReady).info!.cancelAtPeriodEnd, isFalse);
    expect(billing.calls, ['autoRenew:true', 'cancel', 'resume']);
  });
}
