import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/repos/billing_repository.dart';
import '../staff/staff_errors.dart';
import 'subscription_routes.dart';

/// Waits before each re-read after checkout: reads at about 0s, 3s, 8s and 15s.
const List<Duration> kCheckoutRepollDelays = [
  Duration(seconds: 3),
  Duration(seconds: 5),
  Duration(seconds: 7),
];

sealed class SubscriptionState {
  const SubscriptionState();
}

class SubscriptionLoading extends SubscriptionState {
  const SubscriptionLoading();
}

/// [info] is null when offline (the screen is built from the cached [summary]).
class SubscriptionReady extends SubscriptionState {
  const SubscriptionReady({
    required this.info,
    required this.summary,
    required this.offline,
    this.busy = false,
    this.notice,
    this.plans,
    this.refreshTick = 0,
  });

  final SubscriptionInfo? info;
  final BillingSummary? summary;

  /// The server could not be reached: the upgrade button is disabled.
  final bool offline;

  /// A write (checkout, auto-renew, cancel, resume) is in flight.
  final bool busy;

  /// An Arabic line about the last action (error or hint); null when none.
  final String? notice;

  /// `GET /billing/plans`, once loaded (null offline).
  final List<PlanInfo>? plans;

  /// Bumped by every (re)load; keys the payments and referral sections so they refetch with the screen.
  final int refreshTick;

  SubscriptionReady copyWith({
    bool? busy,
    String? notice,
    bool clearNotice = false,
    List<PlanInfo>? plans,
  }) => SubscriptionReady(
    info: info,
    summary: summary,
    offline: offline,
    busy: busy ?? this.busy,
    notice: clearNotice ? null : (notice ?? this.notice),
    plans: plans ?? this.plans,
    refreshTick: refreshTick,
  );
}

class SubscriptionError extends SubscriptionState {
  const SubscriptionError(this.message);
  final String message;
}

bool _unreachable(Object e) =>
    e is NetworkException || (e is ApiException && e.status == 0);

/// The subscription screen's state. Online it reads `GET /billing/subscription`; when
/// the server cannot be reached it falls back to the cached feed summary (offline).
/// Checkout opens the hosted page in the external browser and the screen refetches when
/// the app comes back ([onResumed]).
class SubscriptionCubit extends Cubit<SubscriptionState> {
  SubscriptionCubit(
    this._repo,
    this._open, {
    this.isOwner = false,
    this.repollDelays = kCheckoutRepollDelays,
  }) : super(const SubscriptionLoading());

  final BillingAccess _repo;
  final UrlOpener _open;

  /// Only the owner may start checkout, change auto-renew or cancel; the server
  /// refuses everyone else with 403, this keeps the buttons away (fail closed).
  final bool isOwner;

  /// Waits between the re-reads after returning from checkout (the Paymob webhook lands a few seconds
  /// after the redirect); about 0s, 3s, 8s and 15s in total. Tests pass zero durations.
  final List<Duration> repollDelays;

  bool _awaitingReturn = false;
  int _tick = 0;

  Future<void> load() async {
    final cached = await _repo.cachedSummary();
    try {
      final info = await _repo.subscription();
      if (isClosed) return;
      emit(
        SubscriptionReady(
          info: info,
          summary: cached,
          offline: false,
          refreshTick: ++_tick,
        ),
      );
      await _loadPlans();
    } on Object catch (e) {
      if (isClosed) return;
      if (_unreachable(e) && cached != null) {
        emit(
          SubscriptionReady(
            info: null,
            summary: cached,
            offline: true,
            refreshTick: ++_tick,
          ),
        );
      } else {
        emit(SubscriptionError(staffErrorAr(e)));
      }
    }
  }

  Future<void> _loadPlans() async {
    try {
      final plans = await _repo.plans();
      final s = state;
      if (!isClosed && s is SubscriptionReady) emit(s.copyWith(plans: plans));
    } on Object {
      // The comparison sheet falls back to the cached limits.
    }
  }

  Future<void> refresh() => load();

  /// What a successful payment changes: the status and the paid-until date.
  String? _fingerprint() {
    final s = state;
    final i = s is SubscriptionReady ? s.info : null;
    return i == null ? null : '${i.status}|${i.planCode}|${i.currentPeriodEnd}';
  }

  /// The app came back to the foreground: after a checkout, read the new state and keep re-reading
  /// (the webhook usually lands a few seconds later) until the status or period changes.
  Future<void> onResumed() async {
    if (!_awaitingReturn) return;
    _awaitingReturn = false;
    final before = _fingerprint();
    await load();
    for (final d in repollDelays) {
      if (isClosed || _fingerprint() != before) return;
      await Future<void>.delayed(d);
      if (isClosed) return;
      await load();
    }
  }

  /// Starts a hosted checkout for [planCode] / [interval] (`month` | `year`).
  Future<void> checkout(String planCode, String interval) async {
    final s = state;
    if (!isOwner || !kBillingInAppCta || s is! SubscriptionReady) return;
    if (s.offline || s.busy) return;
    emit(s.copyWith(busy: true, clearNotice: true));
    try {
      final session = await _repo.checkout(planCode, interval);
      final ok = await _open(
        Uri.parse(session.checkoutUrl),
        mode: LaunchMode.externalApplication,
      );
      if (isClosed) return;
      _awaitingReturn = ok;
      emit(
        s.copyWith(
          busy: false,
          notice: ok ? null : 'تعذّر فتح صفحة الدفع. حاول مرة أخرى.',
          clearNotice: ok,
        ),
      );
    } on Object catch (e) {
      if (!isClosed) emit(s.copyWith(busy: false, notice: staffErrorAr(e)));
    }
  }

  Future<void> setAutoRenew(bool enabled) =>
      _write(() => _repo.setAutoRenew(enabled));
  Future<void> cancelRenewal() => _write(_repo.cancel);
  Future<void> resumeRenewal() => _write(_repo.resume);

  Future<void> _write(Future<void> Function() call) async {
    final s = state;
    if (!isOwner || s is! SubscriptionReady || s.offline || s.busy) return;
    emit(s.copyWith(busy: true, clearNotice: true));
    try {
      await call();
      if (isClosed) return;
      await load();
    } on Object catch (e) {
      if (!isClosed) emit(s.copyWith(busy: false, notice: staffErrorAr(e)));
    }
  }
}
