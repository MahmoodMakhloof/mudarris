import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/child_groups.dart';
import '../../data/keyring_store.dart';
import '../../data/push_registrar.dart';
import '../../data/push_unregister_queue.dart';
import '../lan_exam/lan_credentials_store.dart';

enum RedeemStatus { idle, submitting, success, failure }

/// Why a submit failed; the page maps each to Arabic copy.
enum RedeemError {
  invalidFormat,
  cardCode,
  wrongCode,
  rateLimited,
  network,
  unknown,
}

class RedeemState {
  const RedeemState({
    this.status = RedeemStatus.idle,
    this.error,
    this.coolingDown = false,
    this.studentName,
    this.tenantName,
    this.groupId,
  });

  final RedeemStatus status;
  final RedeemError? error;

  /// True for 6 s after a failed request: submit is refused.
  final bool coolingDown;
  final String? studentName;
  final String? tenantName;
  final String? groupId;

  bool get busy => status == RedeemStatus.submitting;
  bool get canSubmit => !busy && !coolingDown && status != RedeemStatus.success;

  RedeemState copyWith({
    RedeemStatus? status,
    RedeemError? error,
    bool? coolingDown,
  }) => RedeemState(
    status: status ?? this.status,
    error: error,
    coolingDown: coolingDown ?? this.coolingDown,
    studentName: studentName,
    tenantName: tenantName,
    groupId: groupId,
  );
}

final _qrSegment = RegExp(
  r'^https?://mudarris\.online/k/([^/?#]+)',
  caseSensitive: false,
);

/// Redeems a typed or scanned code: normalise, redeem, store the key, group it,
/// register push. Never logs or keeps the code or the token.
class RedeemCubit extends Cubit<RedeemState> {
  RedeemCubit({
    required FamilyApi api,
    required KeyringStore keyring,
    required ChildGroups groups,
    Future<String?> Function()? deviceName,
    PushRegistrar push = const NoopPushRegistrar(),
    LanCredentialsStore? lan,
    PushUnregisterQueue? unregister,
    this.cooldown = const Duration(seconds: 6),
  }) : _lan = lan,
       _unregister = unregister,
       _api = api,
       _keyring = keyring,
       _groups = groups,
       _deviceName = deviceName ?? (() async => null),
       _push = push,
       super(const RedeemState());

  final FamilyApi _api;
  final KeyringStore _keyring;
  final ChildGroups _groups;
  final Future<String?> Function() _deviceName;
  final PushRegistrar _push;
  final LanCredentialsStore? _lan;
  final PushUnregisterQueue? _unregister;
  final Duration cooldown;
  Timer? _timer;

  /// An 8-char card code (the attendance QR), bare or inside the QR URL.
  static bool _isCard(String text) {
    final t = text.trim();
    final seg = _qrSegment.firstMatch(t)?.group(1) ?? t;
    return isCardCode(seg.toUpperCase().replaceAll(RegExp(r'[-\s]'), ''));
  }

  Future<void> submit(String raw) async {
    if (!state.canSubmit) return;
    final text = normalizeDigits(raw);
    final code = accessCodeFromQr(text);
    if (code == null) {
      emit(
        RedeemState(
          status: RedeemStatus.failure,
          error: _isCard(text)
              ? RedeemError.cardCode
              : RedeemError.invalidFormat,
        ),
      );
      return;
    }
    emit(const RedeemState(status: RedeemStatus.submitting));
    try {
      final r = await _api.redeem(code, deviceName: await _deviceName());
      final oldToken = await _oldToken(r);
      final entry = await _keyring.add(r, code);
      await _dropOldRegistration(oldToken, r);
      final gid = await _groups.assign(entry);
      try {
        await _push.register(entry);
      } catch (_) {
        // Push is best effort; the key is already stored.
      }
      // The LAN exam needs tickets and challenges, and the phone is online
      // now (it will not be on the teacher's hotspot). Unawaited, errors
      // swallowed: it never holds or fails the redeem.
      final lan = _lan;
      if (lan != null) {
        unawaited(lan.refresh(entry.entryId).catchError((Object _) {}));
      }
      if (isClosed) return;
      emit(
        RedeemState(
          status: RedeemStatus.success,
          studentName: r.student.name,
          tenantName: r.tenant.displayName,
          groupId: gid,
        ),
      );
    } on ApiException catch (e) {
      _fail(
        e.status == 429
            ? RedeemError.rateLimited
            : e.status == 404 && e.code == 'invalid_code'
            ? RedeemError.wrongCode
            : RedeemError.unknown,
      );
    } on NetworkException {
      _fail(RedeemError.network);
    } catch (_) {
      _fail(RedeemError.unknown);
    }
  }

  /// The token a re-redeem is about to replace (read before `add`), or null.
  Future<String?> _oldToken(RedeemResult r) async {
    try {
      final old = (await _keyring.entries())
          .where(
            (e) =>
                e.tenantId == r.tenant.id &&
                e.studentId == r.student.id &&
                e.scope == r.scope,
          )
          .firstOrNull;
      return old == null ? null : await _keyring.token(old.entryId);
    } catch (_) {
      return null;
    }
  }

  /// P4-11: after the replacement is stored, the old token's push registration
  /// is removed, best effort (it may already be dead).
  Future<void> _dropOldRegistration(String? oldToken, RedeemResult r) async {
    if (oldToken == null || oldToken == r.deviceToken) return;
    // Parked first when there is a queue: a failed DELETE is retried later.
    final queue = _unregister;
    if (queue != null) {
      try {
        final id = 'old-${DateTime.now().microsecondsSinceEpoch}';
        await queue.enqueue(id, oldToken);
        await queue.flushOne(id);
        return;
      } catch (_) {}
    }
    try {
      await _api.deletePushToken(oldToken);
    } catch (_) {}
  }

  void _fail(RedeemError e) {
    if (isClosed) return;
    emit(
      RedeemState(status: RedeemStatus.failure, error: e, coolingDown: true),
    );
    _timer?.cancel();
    _timer = Timer(cooldown, () {
      if (!isClosed) {
        emit(state.copyWith(error: state.error, coolingDown: false));
      }
    });
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}
