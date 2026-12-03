import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/keyring_store.dart';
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
  });

  final LanPhase phase;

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
  }) => LanState(
    phase: phase ?? this.phase,
    timedOut: timedOut ?? this.timedOut,
    choices: choices ?? this.choices,
    server: server ?? this.server,
    entry: entry ?? this.entry,
    problem: problem,
    examUrl: examUrl ?? this.examUrl,
    sessionToken: sessionToken ?? this.sessionToken,
  );
}

/// Discover, verify, log in. Never keeps or logs a ticket.
class LanCubit extends Cubit<LanState> {
  LanCubit({
    required LanDiscovery discovery,
    required LanCredentialsStore store,
    required LanClient client,
    required KeyringStore keyring,
    this.searchTimeout = const Duration(seconds: 30),
  }) : _discovery = discovery,
       _store = store,
       _client = client,
       _keyring = keyring,
       super(const LanState());

  final LanDiscovery _discovery;
  final LanCredentialsStore _store;
  final LanClient _client;
  final KeyringStore _keyring;
  final Duration searchTimeout;
  StreamSubscription<LanServer>? _sub;
  Timer? _timer;
  bool _cancelled = false;

  /// Starts the search. Refreshes credentials first (best effort, online).
  Future<void> start() async {
    emit(const LanState());
    _cancelled = false;
    _timer?.cancel();
    _timer = Timer(searchTimeout, () {
      if (!isClosed && state.phase == LanPhase.searching) {
        emit(state.copyWith(timedOut: true));
      }
    });
    await _sub?.cancel();
    _sub = _discovery
        .listen(
          tenantIds: () async => {
            for (final e in await _keyring.entries()) e.tenantId,
          },
        )
        .listen(_onServer, onError: (_) {});
    // Online top-up in parallel: on the hotspot it may never answer.
    unawaited(_topUpAll());
  }

  Future<void> _topUpAll() async {
    try {
      for (final e in await _keyring.entries()) {
        await _store.refreshIfLow(e.entryId);
      }
    } catch (_) {}
  }

  Future<void> _onServer(LanServer s) async {
    if (isClosed || state.phase != LanPhase.searching) return;
    final choices = [
      for (final e in await _keyring.entries())
        if (e.tenantId == s.tenantId) e,
    ];
    if (isClosed || state.phase != LanPhase.searching || choices.isEmpty) {
      return;
    }
    _timer?.cancel();
    await _sub?.cancel();
    _sub = null;
    if (choices.length == 1) {
      emit(state.copyWith(server: s, entry: choices.single));
      await _verify();
    } else {
      emit(
        state.copyWith(phase: LanPhase.choosing, server: s, choices: choices),
      );
    }
  }

  /// The user picked one of [LanState.choices].
  Future<void> choose(KeyEntry e) async {
    if (state.phase != LanPhase.choosing) return;
    emit(state.copyWith(entry: e));
    await _verify();
  }

  Future<void> _verify({bool refreshed = false}) async {
    final s = state.server!, e = state.entry!;
    emit(state.copyWith(phase: LanPhase.verifying));
    final VerifyResult v;
    try {
      v = await _client.verify(s, entryId: e.entryId);
    } catch (_) {
      return _stop(LanPhase.failed, LanProblem.unreachable);
    }
    if (isClosed) return;
    switch (v.kind) {
      case VerifyKind.verified:
        await _login(version: v.version);
      case VerifyKind.unverified:
        emit(state.copyWith(phase: LanPhase.confirmUnverified));
      case VerifyKind.failed:
        _stop(LanPhase.refused, LanProblem.fakeServer);
      case VerifyKind.unreachable:
        _stop(LanPhase.failed, LanProblem.unreachable);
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

  /// The user accepted an unverified server.
  Future<void> confirmUnverified() async {
    if (state.phase != LanPhase.confirmUnverified) return;
    await _login();
  }

  /// The user declined, or backed out.
  void cancel() {
    _cancelled = true;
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
        onAwaitingApproval: () {
          if (!isClosed && state.phase == LanPhase.loggingIn) {
            emit(state.copyWith(phase: LanPhase.awaitingApproval));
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
    }
  }

  void _stop(LanPhase phase, LanProblem problem) {
    if (isClosed) return;
    emit(state.copyWith(phase: phase, problem: problem));
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _sub?.cancel();
    return super.close();
  }
}
