import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/repos/billing_repository.dart';
import '../staff/staff_errors.dart';
import 'subscription_routes.dart';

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
  SubscriptionCubit(this._repo, this._open, {this.isOwner = true})
    : super(const SubscriptionLoading());

  final BillingAccess _repo;
  final UrlOpener _open;

  /// Only the owner may start checkout, change auto-renew or cancel; the server
  /// refuses everyone else with 403, this keeps the buttons away (fail closed).
  final bool isOwner;

  bool _awaitingReturn = false;

  Future<void> load() async {
    final cached = await _repo.cachedSummary();
    try {
      final info = await _repo.subscription();
      if (isClosed) return;
      emit(SubscriptionReady(info: info, summary: cached, offline: false));
      await _loadPlans();
    } on Object catch (e) {
      if (isClosed) return;
      if (_unreachable(e) && cached != null) {
        emit(SubscriptionReady(info: null, summary: cached, offline: true));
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

  /// The app came back to the foreground: after a checkout, read the new state.
  Future<void> onResumed() async {
    if (!_awaitingReturn) return;
    _awaitingReturn = false;
    await load();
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
