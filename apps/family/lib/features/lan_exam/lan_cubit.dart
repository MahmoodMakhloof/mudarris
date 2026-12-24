import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart' show FamilyScope;

import '../../data/keyring_store.dart';
import '../../platform/wifi_binder.dart';
import 'lan_client.dart';
import 'lan_credentials_store.dart';
import 'lan_discovery.dart';

enum LanPhase {
  searching,
  choosing,
  verifying,
  confirmUnverified,
  loggingIn,
  awaitingApproval,
  ready,
  refused,
  failed,
}

/// Why [LanPhase.failed] / [LanPhase.refused] was reached.
enum LanProblem {
  fakeServer,
  staleCredentials,
  unreachable,
  badTicket,
  examNotRunning,
  rateLimited,
  network,

  /// The login's own 403 reasons (docs/LAN_EXAM_PROTOCOL.md).
  alreadyInExam,
  blocked,
  onPaper,
  alreadySubmitted,
  rejected,
}

class LanState {
  const LanState({
    this.phase = LanPhase.searching,
    this.timedOut = false,
    this.choices = const [],
    this.server,
    this.entry,
    this.problem,
    this.examUrl,
    this.sessionToken,
    this.otherPhone = false,
  });

  final LanPhase phase;

  /// With [LanPhase.awaitingApproval]: the exam is open on another phone, and the
  /// teacher was asked to let the student carry on here.
  final bool otherPhone;

  /// 30 s passed with no server heard: the page shows the hotspot hint.
  final bool timedOut;

  /// Keys of the server's tenant, when the user has to pick one.
  final List<KeyEntry> choices;
  final LanServer? server;
  final KeyEntry? entry;
  final LanProblem? problem;
  final Uri? examUrl;
  final String? sessionToken;

  LanState copyWith({
    LanPhase? phase,
    bool? timedOut,
    List<KeyEntry>? choices,
    LanServer? server,
    KeyEntry? entry,
    LanProblem? problem,
    Uri? examUrl,
    String? sessionToken,
    bool? otherPhone,
  }) => LanState(
    phase: phase ?? this.phase,
    timedOut: timedOut ?? this.timedOut,
    choices: choices ?? this.choices,
    server: server ?? this.server,
    entry: entry ?? this.entry,
    problem: problem,
    examUrl: examUrl ?? this.examUrl,
    sessionToken: sessionToken ?? this.sessionToken,
    otherPhone: otherPhone ?? this.otherPhone,
  );
}

/// Discover, verify, log in. Never keeps or logs a ticket.
class LanCubit extends Cubit<LanState> {
  LanCubit({
    required LanDiscovery discovery,
    required LanCredentialsStore store,
    required LanClient client,
    required KeyringStore keyring,
    WifiBinder? wifi,
    this.searchTimeout = const Duration(seconds: 30),
  }) : _wifi = wifi,
       _discovery = discovery,
       _store = store,
       _client = client,
       _keyring = keyring,
       super(const LanState());

  final LanDiscovery _discovery;
  final LanCredentialsStore _store;
  final LanClient _client;
  final KeyringStore _keyring;
  final Duration searchTimeout;
  final WifiBinder? _wifi;
  StreamSubscription<LanServer>? _sub;
  Timer? _timer;
  bool _cancelled = false;

  /// Every server heard this search, by `ip:port`, in the order heard. A
  /// beacon proves nothing: each is verified before it is trusted.
  final _seen = <String, LanServer>{};

  /// Servers that failed verification (or were unreachable): skipped, only
  /// that `ip:port`, while the search goes on.
  final _bad = <String>{};

  /// One verify / login in flight at a time (set synchronously).
  bool _busy = false;
  int _gen = 0;

  static String _key(LanServer s) => '${s.ip}:${s.port}';

  /// Beacons are taken while searching, and after a spoofer or an unreachable
  /// server was skipped (the real one may still show up).
  bool get _canPump =>
      state.phase == LanPhase.searching ||
      (state.phase == LanPhase.refused &&
          state.problem == LanProblem.fakeServer) ||
      (state.phase == LanPhase.failed &&
          state.problem == LanProblem.unreachable);

  /// Starts the search. Refreshes credentials first (best effort, online).
  Future<void> start() async {
    emit(const LanState());
    _cancelled = false;
    _busy = false;
    _gen++;
    _seen.clear();
    _bad.clear();
    _timer?.cancel();
    _timer = Timer(searchTimeout, () {
      if (!isClosed && state.phase == LanPhase.searching) {
        emit(state.copyWith(timedOut: true));
      }
    });
    await _sub?.cancel();
    // Online top-up in parallel: on the hotspot it may never answer. Started
    // before the Wi-Fi binding so it gets its chance on the normal network.
    unawaited(_topUpAll());
    // Discovery, verify and login all go to the hotspot, which has no
    // internet: bind to the Wi-Fi first (the kiosk keeps its own binding).
    try {
      await _wifi?.bind();
    } catch (_) {}
    if (isClosed) return;
    _sub = _discovery
        .listen(
          tenantIds: () async => {
            for (final e in await _keyring.entries()) e.tenantId,
          },
        )
        .listen(_onServer, onError: (_) {});
  }

  /// The phone's list of networks, to join the teacher's.
  Future<void> openNetworks() async {
    try {
      await _wifi?.openNetworks();
    } catch (_) {}
  }

  Future<void> _topUpAll() async {
    try {
      for (final e in await _keyring.entries()) {
        await _store.refreshIfLow(e.entryId);
      }
    } catch (_) {}
  }

  void _onServer(LanServer s) {
    if (isClosed) return;
    _seen.putIfAbsent(_key(s), () => s);
    unawaited(_pump());
  }

  /// Takes the next unverified server, one at a time.
  Future<void> _pump() async {
    if (isClosed || _busy || !_canPump) return;
    final next = _seen.entries.where((e) => !_bad.contains(e.key)).firstOrNull;
    if (next == null) return;
    _busy = true;
    final gen = _gen;
    final s = next.value;
    final List<KeyEntry> choices;
    try {
      // The parent's and the student's codes of one child are one student to the exam.
      final byStudent = <String, KeyEntry>{};
      for (final e in await _keyring.entries()) {
        if (e.tenantId != s.tenantId) continue;
        if (byStudent[e.studentId]?.scope != FamilyScope.student) {
          byStudent[e.studentId] = e;
        }
      }
      choices = [...byStudent.values];
    } catch (_) {
      if (gen == _gen) _busy = false;
      return;
    }
    if (isClosed || gen != _gen || !_canPump) {
      if (gen == _gen) _busy = false;
      return;
    }
    if (choices.isEmpty) {
      _bad.add(next.key);
      _busy = false;
      return _pump();
    }
    _timer?.cancel();
    if (choices.length == 1) {
      emit(state.copyWith(server: s, entry: choices.single));
      await _verify();
    } else {
      emit(
        state.copyWith(phase: LanPhase.choosing, server: s, choices: choices),
      );
      _busy = false;
    }
  }

  /// The user picked one of [LanState.choices].
  Future<void> choose(KeyEntry e) async {
    if (state.phase != LanPhase.choosing || _busy) return;
    _busy = true;
    emit(state.copyWith(entry: e));
    await _verify();
  }

  /// Marks the current server bad and tries the next one heard; with none left
  /// the screen shows [terminal] (and still listens for another beacon).
  void _skipServer(LanProblem problem, LanPhase terminal) {
    final s = state.server;
    if (s != null) _bad.add(_key(s));
    _busy = false;
    if (_seen.keys.any((k) => !_bad.contains(k))) {
      emit(LanState(timedOut: state.timedOut));
      unawaited(_pump());
    } else {
      emit(
        LanState(phase: terminal, problem: problem, timedOut: state.timedOut),
      );
    }
  }

  Future<void> _verify({bool refreshed = false}) async {
    final s = state.server!, e = state.entry!;
    emit(state.copyWith(phase: LanPhase.verifying));
    final VerifyResult v;
    try {
      v = await _client.verify(s, entryId: e.entryId);
    } catch (_) {
      if (isClosed) return;
      return _skipServer(LanProblem.unreachable, LanPhase.failed);
    }
    if (isClosed) return;
    switch (v.kind) {
      case VerifyKind.verified:
        await _stopListening();
        await _login(version: v.version);
      case VerifyKind.unverified:
        await _stopListening();
        _busy = false;
        emit(state.copyWith(phase: LanPhase.confirmUnverified));
      case VerifyKind.failed:
        // Not the teacher's server: skip only this ip:port.
        _skipServer(LanProblem.fakeServer, LanPhase.refused);
      case VerifyKind.unreachable:
        _skipServer(LanProblem.unreachable, LanPhase.failed);
      case VerifyKind.unknownVersion:
        // The phone's data is likely stale (a rotation): one forced refresh if
        // the API is reachable, then verify again.
        if (!refreshed) {
          try {
            await _store.refresh(e.entryId);
            if (isClosed) return;
            return _verify(refreshed: true);
          } catch (_) {}
        }
        _stop(LanPhase.failed, LanProblem.staleCredentials);
    }
    // Top up in the background so the next attempt has challenges.
    unawaited(_store.refreshIfLow(e.entryId).catchError((_) => false));
  }

  Future<void> _stopListening() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  /// The user accepted an unverified server.
  Future<void> confirmUnverified() async {
    if (state.phase != LanPhase.confirmUnverified) return;
    _busy = true;
    await _login();
  }

  /// The user declined, or backed out.
  void cancel() {
    _cancelled = true;
    _busy = false;
    if (state.phase == LanPhase.confirmUnverified ||
        state.phase == LanPhase.awaitingApproval ||
        state.phase == LanPhase.loggingIn) {
      emit(const LanState());
    }
  }

  Future<void> _login({int? version}) async {
    final s = state.server!, e = state.entry!;
    emit(state.copyWith(phase: LanPhase.loggingIn));
    final LoginResult r;
    try {
      r = await _client.login(
        s,
        e,
        version: version,
        onAwaitingApproval: (otherPhone) {
          if (!isClosed && !_cancelled && state.phase == LanPhase.loggingIn) {
            emit(
              state.copyWith(
                phase: LanPhase.awaitingApproval,
                otherPhone: otherPhone,
              ),
            );
          }
        },
        isCancelled: () => _cancelled || isClosed,
      );
    } catch (_) {
      return _stop(LanPhase.failed, LanProblem.network);
    }
    if (isClosed || _cancelled) return;
    switch (r.kind) {
      case LoginKind.session:
        _busy = false;
        emit(
          state.copyWith(
            phase: LanPhase.ready,
            examUrl: r.examUrl,
            sessionToken: r.sessionToken,
          ),
        );
      case LoginKind.awaitingApproval:
        _stop(LanPhase.failed, LanProblem.network);
      case LoginKind.badTicket:
        _stop(LanPhase.failed, LanProblem.badTicket);
      case LoginKind.examNotRunning:
        _stop(LanPhase.failed, LanProblem.examNotRunning);
      case LoginKind.rateLimited:
        _stop(LanPhase.failed, LanProblem.rateLimited);
      case LoginKind.alreadyInExam:
        _stop(LanPhase.failed, LanProblem.alreadyInExam);
      case LoginKind.rejected:
        _stop(LanPhase.failed, LanProblem.rejected);
      // Final for this student: nothing to retry (the teacher has to act).
      case LoginKind.blocked:
        _stop(LanPhase.refused, LanProblem.blocked);
      case LoginKind.onPaper:
        _stop(LanPhase.refused, LanProblem.onPaper);
      case LoginKind.alreadySubmitted:
        _stop(LanPhase.refused, LanProblem.alreadySubmitted);
    }
  }

  void _stop(LanPhase phase, LanProblem problem) {
    _busy = false;
    if (isClosed) return;
    emit(state.copyWith(phase: phase, problem: problem));
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _sub?.cancel();
    // Closed without a kiosk: give the normal network back. After a session
    // the kiosk owns the binding and releases it itself (a second unbind here
    // could only race it).
    if (state.phase != LanPhase.ready) {
      unawaited(_wifi?.unbind().catchError((Object _) => false));
    }
    return super.close();
  }
}
