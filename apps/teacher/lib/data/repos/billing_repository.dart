import 'dart:async';
import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

/// The cached plan, status and limits (the `tenant_billing_summary` feed row), for the
/// home banner and the subscription screen while offline. Widget tests fake it.
abstract interface class BillingSummaryAccess {
  /// The cached summary (null before the first pull), then again after every change.
  Stream<BillingSummary?> watch();

  /// The cached summary once.
  Future<BillingSummary?> read();

  /// Whether the platform takes payments, as the server last said; null before it ever did. Kept on the device: the home
  /// must not change under the teacher's thumb when the answer comes, a moment after it opened.
  Future<bool?> paymentsOpen();
  Future<void> keepPaymentsOpen(bool open);
}

/// `local_prefs` key of [BillingSummaryAccess.paymentsOpen] (`1` or `0`).
const _paymentsOpenKey = 'payments_open';

/// Reads the local `tenant_billing_summary` table. Read only: the row is written by the
/// feed applier and by nothing else.
class BillingSummaryRepository implements BillingSummaryAccess {
  /// [changes] fires after a feed page was applied.
  BillingSummaryRepository({required Database db, Stream<void>? changes})
    : _db = db,
      _external = changes;

  final Database _db;
  final Stream<void>? _external;

  @override
  Future<BillingSummary?> read() async {
    final rows = await _db.query('tenant_billing_summary', limit: 1);
    if (rows.isEmpty) return null;
    final data = (jsonDecode(rows.first['data']! as String) as Map)
        .cast<String, dynamic>();
    return BillingSummary.fromJson({'id': rows.first['id'], ...data});
  }

  @override
  Future<bool?> paymentsOpen() async {
    final rows = await _db.query(
      'local_prefs',
      where: 'key = ?',
      whereArgs: [_paymentsOpenKey],
    );
    return rows.isEmpty ? null : rows.first['value'] == '1';
  }

  @override
  Future<void> keepPaymentsOpen(bool open) => _db.insert('local_prefs', {
    'key': _paymentsOpenKey,
    'value': open ? '1' : '0',
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Stream<BillingSummary?> watch() {
    late StreamController<BillingSummary?> out;
    StreamSubscription<void>? ext;
    String? last;
    var first = true;
    Future<void> emit() async {
      final BillingSummary? s;
      try {
        s = await read();
      } on Object {
        return; // database closed under us (logout): nothing to show
      }
      if (out.isClosed) return;
      final key = s == null ? null : jsonEncode(s.raw);
      if (!first && key == last) return;
      first = false;
      last = key;
      out.add(s);
    }

    out = StreamController<BillingSummary?>(
      onListen: () {
        ext = _external?.listen((_) => emit());
        emit();
      },
      onCancel: () => ext?.cancel(),
    );
    return out.stream;
  }
}

/// What the subscription screen, the home card and the limit sheet need from billing.
/// Online calls throw [ApiException] / [NetworkException]; widget tests fake it.
abstract interface class BillingAccess {
  Future<SubscriptionInfo> subscription();
  Future<List<PlanInfo>> plans();
  Future<CheckoutSession> checkout(String planCode, String interval);
  Future<List<PaymentRow>> payments();
  Future<Onboarding> onboarding();
  Future<ReferralInfo> referral();
  Future<void> setAutoRenew(bool enabled);
  Future<void> cancel();
  Future<void> resume();

  /// The cached summary (null before the first pull); the offline fallback.
  Future<BillingSummary?> cachedSummary();
}

/// [BillingAccess] over [BillingApi] plus the session's cached summary.
class BillingRepository implements BillingAccess {
  BillingRepository(this._api, {Future<BillingSummary?> Function()? cached})
    : _cached = cached;

  final BillingApi _api;
  final Future<BillingSummary?> Function()? _cached;

  @override
  Future<SubscriptionInfo> subscription() => _api.subscription();
  @override
  Future<List<PlanInfo>> plans() => _api.plans();
  @override
  Future<CheckoutSession> checkout(String planCode, String interval) =>
      _api.checkout(planCode, interval);
  @override
  Future<List<PaymentRow>> payments() => _api.payments();
  @override
  Future<Onboarding> onboarding() => _api.onboarding();
  @override
  Future<ReferralInfo> referral() => _api.referral();
  @override
  Future<void> setAutoRenew(bool enabled) => _api.setAutoRenew(enabled);
  @override
  Future<void> cancel() => _api.cancel();
  @override
  Future<void> resume() => _api.resume();

  @override
  Future<BillingSummary?> cachedSummary() async {
    try {
      return await _cached?.call();
    } on Object {
      return null;
    }
  }
}
