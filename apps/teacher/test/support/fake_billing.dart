import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/billing_repository.dart';

/// What the plans of these tests are called; the server sends the name with everything.
String _planName(String code) =>
    const {'basic': 'أساسي', 'pro': 'محترف', 'center': 'خبير'}[code] ?? code;

Map<String, dynamic> subscriptionJson({
  String status = 'active',
  String plan = 'basic',
  int students = 10,
  int assistants = 0,
  int? maxStudents = 120,
  int maxAssistants = 1,
  int? daysLeft = 20,
  bool autoRenew = false,
  bool cancelAtPeriodEnd = false,
  Map<String, dynamic>? card,
  String? interval = 'month',
  bool paid = true,
  bool paymentsOpen = true,
}) => {
  'paymentsOpen': paymentsOpen,
  'status': status,
  'planCode': plan,
  'planName': _planName(plan),
  'interval': interval,
  'trialEndsAt': status == 'trial' ? '2026-12-20T21:00:00.000Z' : null,
  'currentPeriodEnd': paid ? '2026-12-31T21:00:00.000Z' : null,
  'pastDueSince': null,
  'daysLeft': daysLeft,
  'autoRenew': autoRenew,
  'cancelAtPeriodEnd': cancelAtPeriodEnd,
  'paymentMethod': null,
  'creditMonths': 0,
  'usage': {'students': students, 'assistants': assistants},
  'limits': {'maxStudents': maxStudents, 'maxAssistants': maxAssistants},
  'card': card,
};

BillingSummary summaryOf({
  String status = 'active',
  String plan = 'basic',
  int? maxStudents = 120,
  int maxAssistants = 1,
  String? trialEndsAt,
}) => BillingSummary.fromJson({
  'id': 't1',
  'planCode': plan,
  'planName': _planName(plan),
  'status': status,
  'trialEndsAt': trialEndsAt,
  'currentPeriodEnd': '2026-12-31T21:00:00.000Z',
  'cancelAtPeriodEnd': false,
  'pastDueSince': null,
  'maxStudents': maxStudents,
  'maxAssistants': maxAssistants,
});

PlanInfo planOf(
  String code,
  String name,
  String month,
  String year,
  int? max,
  int assistants, {
  bool recommended = false,
}) => PlanInfo.fromJson({
  'code': code,
  'nameAr': name,
  'priceMonthEgp': month,
  'priceYearEgp': year,
  'maxStudents': max,
  'maxAssistants': assistants,
  'recommended': recommended,
});

Onboarding onboardingOf(int done, {bool paymentsOpen = true}) =>
    Onboarding.fromJson({
      'paymentsOpen': paymentsOpen,
      'items': [
        for (final (i, k) in const [
          'group_created',
          'students_added',
          'attendance_taken',
          'invoices_issued',
          'family_code_shared',
        ].indexed)
          {'key': k, 'reachedAt': i < done ? '2026-12-01T10:00:00.000Z' : null},
      ],
    });

class FakeBillingAccess implements BillingAccess {
  FakeBillingAccess({Map<String, dynamic>? info})
    : info = info ?? subscriptionJson();

  Map<String, dynamic> info;
  Object? subscriptionError;
  BillingSummary? cached;
  Onboarding? onboardingValue;
  Object? onboardingError;
  List<PlanInfo> planList = [
    planOf('basic', 'أساسي', '199.00', '1990.00', 120, 1),
    planOf('pro', 'محترف', '399.00', '3990.00', 400, 5, recommended: true),
    planOf('center', 'خبير', '699.00', '6990.00', null, 15),
  ];
  Object? checkoutError;
  final calls = <String>[];
  int subscriptionReads = 0;
  void Function()? onRead;

  @override
  Future<SubscriptionInfo> subscription() async {
    subscriptionReads++;
    onRead?.call();
    if (subscriptionError != null) throw subscriptionError!;
    return SubscriptionInfo.fromJson(info);
  }

  @override
  Future<List<PlanInfo>> plans() async => planList;

  @override
  Future<CheckoutSession> checkout(String planCode, String interval) async {
    calls.add('checkout:$planCode:$interval');
    if (checkoutError != null) throw checkoutError!;
    return CheckoutSession.fromJson({
      'checkoutUrl': 'https://pay.example.test/c/1',
      'paymentId': 'p1',
    });
  }

  @override
  Future<List<PaymentRow>> payments() async => [
    PaymentRow.fromJson({
      'id': 'p0',
      'kind': 'initial',
      'planCode': 'basic',
      'planName': 'أساسي',
      'interval': 'month',
      'amountEgp': '199.00',
      'status': 'success',
      'method': 'card',
      'createdAt': '2026-11-30T10:00:00.000Z',
      'paidAt': '2026-11-30T10:01:00.000Z',
    }),
  ];

  @override
  Future<Onboarding> onboarding() async {
    if (onboardingError != null) throw onboardingError!;
    return onboardingValue ?? onboardingOf(0);
  }

  @override
  Future<ReferralInfo> referral() async => ReferralInfo.fromJson({
    'code': 'ABCD12',
    'link': 'https://mudarris.example/r/ABCD12',
    'familyInviteLink': null,
    'rewards': <Object>[],
    'monthsGrantedThisYear': 2,
    'capRemaining': 10,
  });

  @override
  Future<void> setAutoRenew(bool enabled) async {
    calls.add('autoRenew:$enabled');
    info = {...info, 'autoRenew': enabled};
  }

  @override
  Future<void> cancel() async {
    calls.add('cancel');
    info = {...info, 'cancelAtPeriodEnd': true};
  }

  @override
  Future<void> resume() async {
    calls.add('resume');
    info = {...info, 'cancelAtPeriodEnd': false};
  }

  @override
  Future<BillingSummary?> cachedSummary() async => cached;
}

class FakeBillingSummaryAccess implements BillingSummaryAccess {
  FakeBillingSummaryAccess([this.value, this.open = true]);
  BillingSummary? value;

  /// What the device remembers of [paymentsOpen].
  bool? open;

  @override
  Future<bool?> paymentsOpen() async => open;

  @override
  Future<void> keepPaymentsOpen(bool open) async => this.open = open;

  @override
  Future<BillingSummary?> read() async => value;

  @override
  Stream<BillingSummary?> watch() async* {
    yield value;
  }
}
