import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:test/test.dart';

class _Tokens implements TokenProvider {
  @override
  Future<String?> accessToken() async => 'acc-1';
  @override
  Future<String?> refreshAfter401() async => null;
}

http.Response _json(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

const _sub = {
  'status': 'trial',
  'planCode': 'pro',
  'planName': 'محترف',
  'interval': 'month',
  'trialEndsAt': '2026-12-30T10:00:00.000Z',
  'currentPeriodEnd': null,
  'pastDueSince': null,
  'daysLeft': 26,
  'autoRenew': false,
  'cancelAtPeriodEnd': false,
  'paymentMethod': null,
  'creditMonths': 1,
  'usage': {'students': 3, 'assistants': 0},
  'limits': {'maxStudents': null, 'maxAssistants': 5},
};

(BillingApi, List<http.Request>) make(http.Response Function(http.Request) h) {
  final seen = <http.Request>[];
  final api = ApiClient(
    baseUrl: Uri.parse('https://mudarris.online/api'),
    http: MockClient((r) async {
      seen.add(r);
      return h(r);
    }),
    tokens: _Tokens(),
  );
  return (BillingApi(api), seen);
}

void main() {
  test(
    'subscription: null maxStudents is unlimited, unknown status is unknown',
    () async {
      final (api, seen) = make((_) => _json({..._sub, 'status': 'frozen'}));
      final s = await api.subscription();
      expect(seen.single.method, 'GET');
      expect(seen.single.url.path, '/api/billing/subscription');
      expect(seen.single.headers['authorization'], 'Bearer acc-1');
      expect(s.status, SubStatus.unknown);
      expect(s.planName, 'محترف');
      expect(s.maxStudents, isNull);
      expect(s.maxAssistants, 5);
      expect(s.usage.students, 3);
      expect(s.daysLeft, 26);
      expect(s.creditMonths, 1);
      expect(s.card, isNull);
    },
  );

  test('subscription: whether anybody can pay yet', () async {
    for (final (json, open) in [
      (_sub, true),
      ({..._sub, 'paymentsOpen': false}, false),
    ]) {
      final (api, _) = make((_) => _json(json));
      expect((await api.subscription()).paymentsOpen, open);
    }
  });

  test('subscription: owner card display fields', () async {
    final (api, _) = make(
      (_) => _json({
        ..._sub,
        'status': 'active',
        'card': {'last4': '4242', 'brand': 'visa'},
      }),
    );
    final s = await api.subscription();
    expect(s.status, SubStatus.active);
    expect(s.card!.last4, '4242');
  });

  test('plans: wrapped list, prices as Money, center unlimited', () async {
    final (api, _) = make(
      (_) => _json({
        'plans': [
          {
            'code': 'basic',
            'nameAr': 'أساسي',
            'recommended': false,
            'priceMonthEgp': '199.00',
            'priceYearEgp': '1990.00',
            'maxStudents': 120,
            'maxAssistants': 1,
          },
          {
            'code': 'center',
            'nameAr': 'خبير',
            'recommended': true,
            'priceMonthEgp': '699.00',
            'priceYearEgp': '6990.00',
            'maxStudents': null,
            'maxAssistants': 15,
          },
        ],
      }),
    );
    final p = await api.plans();
    expect(p.first.priceMonth, const Money(19900));
    expect(p.first.maxStudents, 120);
    expect(p.last.priceYear, const Money(699000));
    expect(p.last.maxStudents, isNull);
    expect(p.map((x) => x.recommended), [false, true]);
  });

  test(
    'checkout posts the server contract (camelCase planCode) and returns the url',
    () async {
      final (api, seen) = make(
        (_) => _json({
          'checkoutUrl': 'https://pay.example/c/1',
          'paymentId': 'p1',
        }, 201),
      );
      final c = await api.checkout('pro', 'year');
      expect(seen.single.method, 'POST');
      expect(seen.single.url.path, '/api/billing/checkout');
      expect(jsonDecode(utf8.decode(seen.single.bodyBytes)), {
        'planCode': 'pro',
        'interval': 'year',
      });
      expect(c.checkoutUrl, 'https://pay.example/c/1');
      expect(c.paymentId, 'p1');
      expect(() => api.checkout('pro', 'week'), throwsArgumentError);
    },
  );

  test('payments, onboarding, referral parse', () async {
    final (api, _) = make((r) {
      switch (r.url.path) {
        case '/api/billing/payments':
          return _json({
            'payments': [
              {
                'id': 'a',
                'kind': 'initial',
                'planCode': 'pro',
                'planName': 'محترف',
                'interval': 'month',
                'amountEgp': '399.00',
                'status': 'success',
                'method': 'card',
                'createdAt': '2026-12-01T10:00:00.000Z',
                'paidAt': '2026-12-01T10:01:00.000Z',
              },
              {
                'id': 'b',
                'kind': 'renewal',
                'planCode': 'pro',
                'planName': 'محترف',
                'interval': 'month',
                'amountEgp': '399.00',
                'status': 'pending',
                'method': null,
                'createdAt': '2026-12-02T10:00:00.000Z',
                'paidAt': null,
              },
            ],
          });
        case '/api/billing/onboarding':
          return _json({
            'items': [
              {'key': 'group_created', 'reachedAt': '2026-12-01T10:00:00.000Z'},
              {'key': 'students_added', 'reachedAt': null},
            ],
          });
        default:
          return _json({
            'code': 'ab12cd',
            'link': 'https://mudarris.online/join?ref=ab12cd',
            'familyInviteLink': null,
            'rewards': [
              {
                'id': 'r1',
                'source': 'teacher',
                'status': 'granted',
                'months': 1,
                'grantedAt': '2026-12-03T10:00:00.000Z',
                'createdAt': '2026-12-03T09:00:00.000Z',
              },
            ],
            'monthsGrantedThisYear': 1,
            'capRemaining': 11,
          });
      }
    });
    final p = await api.payments();
    expect(p.first.amount, const Money(39900));
    expect(p.last.paidAt, isNull);
    expect(p.last.method, isNull);
    final o = await api.onboarding();
    expect(o.items.map((i) => i.done), [true, false]);
    expect(o.doneCount, 1);
    expect(o.complete, isFalse);
    expect(o.paymentsOpen, isTrue, reason: 'a server that does not say');
    final r = await api.referral();
    expect(r.code, 'ab12cd');
    expect(r.familyInviteLink, isNull);
    expect(r.capRemaining, 11);
    expect(r.rewards.single.months, 1);
  });

  test(
    'setAutoRenew / cancel / resume accept 201 and send the right bodies',
    () async {
      final (api, seen) = make((_) => _json(_sub, 201));
      await api.setAutoRenew(true);
      await api.cancel();
      await api.resume();
      expect(seen.map((r) => r.url.path), [
        '/api/billing/auto-renew',
        '/api/billing/cancel',
        '/api/billing/resume',
      ]);
      expect(jsonDecode(utf8.decode(seen[0].bodyBytes)), {'enabled': true});
      expect(jsonDecode(utf8.decode(seen[1].bodyBytes)), <String, dynamic>{});
    },
  );

  test('plan_limit_reached exposes resource, limit, used', () async {
    final (api, _) = make(
      (_) => _json({
        'error': {
          'code': 'plan_limit_reached',
          'message': 'Plan limit reached for student (120/120)',
          'details': {
            'resource': 'student',
            'limit': 120,
            'used': 120,
            'upgrade_hint': 'upgrade_plan',
          },
        },
      }, 403),
    );
    try {
      await api.checkout('basic', 'month');
      fail('should throw');
    } on ApiException catch (e) {
      expect(e.isPlanLimit, isTrue);
      expect(e.isSuspended, isFalse);
      expect(e.resource, 'student');
      expect(e.limit, 120);
      expect(e.used, 120);
      expect(e.details!['upgrade_hint'], 'upgrade_plan');
    }
  });

  test('subscription_suspended is isSuspended; no details is fine', () async {
    final (api, _) = make(
      (_) => _json({
        'error': {'code': 'subscription_suspended', 'message': 'x'},
      }, 403),
    );
    try {
      await api.cancel();
      fail('should throw');
    } on ApiException catch (e) {
      expect(e.isSuspended, isTrue);
      expect(e.isPlanLimit, isFalse);
      expect(e.details, isNull);
      expect(e.limit, isNull);
    }
  });

  test('CommandResult carries rejection details', () {
    final r = CommandResult.fromJson({
      'commandId': 'c1',
      'status': 'rejected',
      'code': 'plan_limit_reached',
      'message': 'm',
      'details': {'resource': 'student', 'limit': 120, 'used': 121},
    });
    expect(r.isPlanLimit, isTrue);
    expect(r.details!['used'], 121);
  });

  test('FakeApi serves the billing routes the client parses', () async {
    final fake = FakeApi(clock: () => DateTime.utc(2026, 12, 4, 10));
    final s = await fake.signIn(
      email: FakeApi.ownerEmail,
      password: FakeApi.ownerPassword,
    );
    final api = BillingApi(s.api);
    expect((await api.subscription()).status, SubStatus.trial);
    expect((await api.plans()).last.maxStudents, isNull);
    expect((await api.onboarding()).items, hasLength(5));
    expect((await api.referral()).capRemaining, 12);
    expect((await api.checkout('pro', 'month')).checkoutUrl, contains('https'));
    await api.cancel();
    expect((await api.subscription()).cancelAtPeriodEnd, isTrue);
    await api.resume();
    expect((await api.subscription()).cancelAtPeriodEnd, isFalse);
    await api.setAutoRenew(true);
    expect((await api.subscription()).autoRenew, isTrue);
  });
}
