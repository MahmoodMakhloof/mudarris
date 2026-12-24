import '../core/money.dart';
import '../feed/billing_summary.dart';
import '../feed/feed_json.dart';
import '../http/api_client.dart';

DateTime? _date(Object? v) => v == null ? null : DateTime.parse(v as String);

/// `usage` and `limits` of `GET /billing/subscription`.
class BillingUsage {
  BillingUsage.fromJson(Map<String, dynamic> usage, Map<String, dynamic> limits)
    : students = usage['students'] as int,
      assistants = usage['assistants'] as int,
      maxStudents = limits['maxStudents'] as int?,
      maxAssistants = limits['maxAssistants'] as int;

  final int students;
  final int assistants;

  /// Null = unlimited.
  final int? maxStudents;
  final int maxAssistants;
}

/// Display fields of the saved card (the token never leaves the server). Owner only.
class CardInfo {
  CardInfo.fromJson(Map<String, dynamic> j)
    : last4 = j['last4'] as String,
      brand = j['brand'] as String?;

  final String last4;
  final String? brand;
}

/// `GET /billing/subscription` (and the answer of auto-renew / cancel / resume).
class SubscriptionInfo {
  SubscriptionInfo.fromJson(this.raw)
    : status = SubStatus.decode(raw['status']),
      planCode = raw['planCode'] as String,
      planName = raw['planName'] as String,
      interval = raw['interval'] as String?,
      trialEndsAt = _date(raw['trialEndsAt']),
      currentPeriodEnd = _date(raw['currentPeriodEnd']),
      pastDueSince = _date(raw['pastDueSince']),
      daysLeft = raw['daysLeft'] as int?,
      autoRenew = raw['autoRenew'] as bool? ?? false,
      cancelAtPeriodEnd = raw['cancelAtPeriodEnd'] as bool? ?? false,
      paymentMethod = raw['paymentMethod'] as String?,
      creditMonths = raw['creditMonths'] as int? ?? 0,
      paymentsOpen = raw['paymentsOpen'] as bool? ?? true,
      usage = BillingUsage.fromJson(
        jsonMap(raw['usage']),
        jsonMap(raw['limits']),
      ),
      card = raw['card'] == null
          ? null
          : CardInfo.fromJson(jsonMap(raw['card']));

  final Map<String, dynamic> raw;
  final SubStatus status;
  final String planCode;

  /// The plan's Arabic name (the platform admin names the plans).
  final String planName;

  /// `month` / `year`; null before the first payment.
  final String? interval;
  final DateTime? trialEndsAt;
  final DateTime? currentPeriodEnd;
  final DateTime? pastDueSince;

  /// Cairo calendar days until the trial / paid period ends (never negative); null if none.
  final int? daysLeft;
  final bool autoRenew;
  final bool cancelAtPeriodEnd;

  /// `card` / `wallet` / `instapay` (open set) or null.
  final String? paymentMethod;
  final int creditMonths;

  /// False while the platform takes no payments: no trial ends then, and there is nothing to subscribe to yet.
  final bool paymentsOpen;
  final BillingUsage usage;

  /// Null for non-owners or when no card is saved.
  final CardInfo? card;

  /// Null = unlimited.
  int? get maxStudents => usage.maxStudents;
  int get maxAssistants => usage.maxAssistants;
}

/// One entry of `GET /billing/plans` (public).
class PlanInfo {
  PlanInfo.fromJson(Map<String, dynamic> j)
    : code = j['code'] as String,
      nameAr = j['nameAr'] as String,
      priceMonth = Money.parse(j['priceMonthEgp'] as String),
      priceYear = Money.parse(j['priceYearEgp'] as String),
      maxStudents = j['maxStudents'] as int?,
      maxAssistants = j['maxAssistants'] as int,
      recommended = j['recommended'] as bool;

  /// Any code the server made up: show [nameAr], never this.
  final String code;
  final String nameAr;
  final Money priceMonth;
  final Money priceYear;

  /// Null = unlimited.
  final int? maxStudents;
  final int maxAssistants;

  /// The one plan the platform admin points most teachers at.
  final bool recommended;
}

/// `POST /billing/checkout`: send the owner to [checkoutUrl] (the hosted Paymob page).
class CheckoutSession {
  CheckoutSession.fromJson(Map<String, dynamic> j)
    : checkoutUrl = j['checkoutUrl'] as String,
      paymentId = j['paymentId'] as String;

  final String checkoutUrl;
  final String paymentId;
}

/// One entry of `GET /billing/payments` (owner only, newest first).
class PaymentRow {
  PaymentRow.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      kind = j['kind'] as String,
      planCode = j['planCode'] as String,
      planName = j['planName'] as String,
      interval = j['interval'] as String,
      amount = Money.parse(j['amountEgp'] as String),
      status = j['status'] as String,
      method = j['method'] as String?,
      createdAt = DateTime.parse(j['createdAt'] as String),
      paidAt = _date(j['paidAt']);

  final String id;

  /// `initial` / `renewal` / `upgrade` (open set).
  final String kind;
  final String planCode;
  final String planName;
  final String interval;
  final Money amount;

  /// `pending` / `success` / `failed` / `refunded` (open set).
  final String status;
  final String? method;
  final DateTime createdAt;
  final DateTime? paidAt;
}

/// One onboarding checklist item.
class OnboardingItem {
  OnboardingItem.fromJson(Map<String, dynamic> j)
    : key = j['key'] as String,
      reachedAt = _date(j['reachedAt']);

  /// `group_created`, `students_added`, `attendance_taken`, `invoices_issued`,
  /// `family_code_shared` (open set).
  final String key;
  final DateTime? reachedAt;
  bool get done => reachedAt != null;
}

/// The checklist in the server's order.
class Onboarding {
  Onboarding.fromJson(Map<String, dynamic> j)
    : items = mapList(j['items'], OnboardingItem.fromJson),
      paymentsOpen = j['paymentsOpen'] as bool? ?? true;

  final List<OnboardingItem> items;

  /// See [SubscriptionInfo.paymentsOpen]; here because the home asks for this answer anyway.
  final bool paymentsOpen;
  int get doneCount => items.where((i) => i.done).length;
  bool get complete => items.isNotEmpty && doneCount == items.length;
}

/// One referral reward.
class ReferralReward {
  ReferralReward.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      source = j['source'] as String?,
      status = j['status'] as String,
      months = j['months'] as int,
      grantedAt = _date(j['grantedAt']),
      createdAt = _date(j['createdAt']);

  final String id;
  final String? source;

  /// `pending` / `granted` / `held_fraud` / `capped` (open set).
  final String status;
  final int months;
  final DateTime? grantedAt;
  final DateTime? createdAt;
}

/// `GET /billing/referral` (owner only).
class ReferralInfo {
  ReferralInfo.fromJson(Map<String, dynamic> j)
    : code = j['code'] as String?,
      link = j['link'] as String?,
      familyInviteLink = j['familyInviteLink'] as String?,
      rewards = mapList(j['rewards'], ReferralReward.fromJson),
      monthsGrantedThisYear = j['monthsGrantedThisYear'] as int,
      capRemaining = j['capRemaining'] as int;

  final String? code;
  final String? link;
  final String? familyInviteLink;
  final List<ReferralReward> rewards;
  final int monthsGrantedThisYear;
  final int capRemaining;
}

/// `/billing/*` (staff; most routes owner only, `403 forbidden` otherwise). Any `2xx`
/// is success (the POSTs answer `201`). Plan-limit / suspension refusals elsewhere are
/// `ApiException.isPlanLimit` / `isSuspended`.
class BillingApi {
  BillingApi(this._api);

  final ApiClient _api;

  Future<SubscriptionInfo> subscription() async {
    final r = await _api.send('GET', '/billing/subscription');
    return SubscriptionInfo.fromJson(r.jsonMap);
  }

  /// Public; the plans on sale, cheapest first.
  Future<List<PlanInfo>> plans() async {
    final r = await _api.send('GET', '/billing/plans');
    return mapList(r.jsonMap['plans'], PlanInfo.fromJson);
  }

  /// Starts a Paymob checkout. [interval] is `month` or `year`. The server body keys
  /// are camelCase (`planCode`), not the plan's snake_case; the amount is never sent.
  Future<CheckoutSession> checkout(String planCode, String interval) async {
    if (interval != 'month' && interval != 'year') {
      throw ArgumentError.value(interval, 'interval', 'month or year');
    }
    final r = await _api.send(
      'POST',
      '/billing/checkout',
      json: {'planCode': planCode, 'interval': interval},
    );
    return CheckoutSession.fromJson(r.jsonMap);
  }

  /// Owner only, newest first (up to 100).
  Future<List<PaymentRow>> payments() async {
    final r = await _api.send('GET', '/billing/payments');
    return mapList(r.jsonMap['payments'], PaymentRow.fromJson);
  }

  Future<Onboarding> onboarding() async {
    final r = await _api.send('GET', '/billing/onboarding');
    return Onboarding.fromJson(r.jsonMap);
  }

  Future<ReferralInfo> referral() async {
    final r = await _api.send('GET', '/billing/referral');
    return ReferralInfo.fromJson(r.jsonMap);
  }

  /// `409 no_saved_card` when enabling without a saved card.
  Future<void> setAutoRenew(bool enabled) async {
    await _api.send('POST', '/billing/auto-renew', json: {'enabled': enabled});
  }

  Future<void> cancel() async {
    await _api.send('POST', '/billing/cancel', json: const <String, Object?>{});
  }

  Future<void> resume() async {
    await _api.send('POST', '/billing/resume', json: const <String, Object?>{});
  }
}
