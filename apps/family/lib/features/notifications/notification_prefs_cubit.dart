import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/decode_recheck.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';

const notificationPrefsPath = '/family/notification-preferences';

class NotificationPrefsState {
  const NotificationPrefsState({
    this.loaded = false,
    this.hasData = false,
    this.available = const [],
    this.muted = const {},
    this.saving = false,
    this.saveFailed = false,
    this.refreshing = false,
    this.fetchedAt,
    this.error,
    this.rechecking = false,
  });
  final bool loaded;

  /// The preferences were read (from the cache or the network).
  final bool hasData;

  /// The kinds this key may mute, in the server's order.
  final List<FamilyNotificationKind> available;
  final Set<FamilyNotificationKind> muted;
  final bool saving;
  final bool saveFailed;
  final bool refreshing;
  final DateTime? fetchedAt;
  final FamilyReadError? error;
  final bool rechecking;

  NotificationPrefsState copy({
    Set<FamilyNotificationKind>? muted,
    bool? saving,
    bool? saveFailed,
  }) => NotificationPrefsState(
    loaded: loaded,
    hasData: hasData,
    available: available,
    muted: muted ?? this.muted,
    saving: saving ?? this.saving,
    saveFailed: saveFailed ?? this.saveFailed,
    refreshing: refreshing,
    fetchedAt: fetchedAt,
    error: error,
    rechecking: rechecking,
  );
}

/// The mute list of one key: toggles for that key's `available` kinds, and
/// `PUT` of the whole `mutedKinds` list on every change.
///
/// A kind the app does not know is never shown or sent, and a key that is not
/// a parent key (fail closed) never sees or sends `payment_recorded`, whatever
/// the server lists. A `401` drops only this key. A body that does not decode,
/// or a `403`, goes through [DecodeRecheck].
class NotificationPrefsCubit extends Cubit<NotificationPrefsState> {
  NotificationPrefsCubit({
    required FamilyReadRepository reads,
    required KeyringStore keyring,
    required FamilyApi api,
    required KeyEntry entry,
    required Future<bool> Function(String entryId) recheckScope,
  }) : _reads = reads,
       _keyring = keyring,
       _api = api,
       _entryId = entry.entryId,
       _scope = entry.scope,
       _recheck = recheckScope,
       _follow = DecodeRecheck(
         reads: reads,
         entryId: entry.entryId,
         recheck: recheckScope,
       ),
       super(const NotificationPrefsState()) {
    _sub = _reads
        .watch<NotificationPrefs>(
          _entryId,
          notificationPrefsPath,
          NotificationPrefs.fromJson,
        )
        .listen(_onCached);
  }

  final FamilyReadRepository _reads;
  final KeyringStore _keyring;
  final FamilyApi _api;
  final String _entryId;
  final DecodeRecheck _follow;
  final Future<bool> Function(String entryId) _recheck;
  FamilyScope _scope;
  StreamSubscription<Cached<NotificationPrefs>>? _sub;

  bool _offered(FamilyNotificationKind k) =>
      k != FamilyNotificationKind.unknown &&
      (k != FamilyNotificationKind.paymentRecorded ||
          _scope == FamilyScope.parent);

  List<FamilyNotificationKind> _clean(List<FamilyNotificationKind> kinds) => [
    for (final k in kinds)
      if (_offered(k)) k,
  ];

  void _onCached(Cached<NotificationPrefs> c) {
    if (isClosed) return;
    final follow = _follow.arm(c as Cached<Object>);
    final d = c.data;
    final available = d == null ? state.available : _clean(d.available);
    emit(
      NotificationPrefsState(
        loaded: true,
        hasData: d != null || state.hasData,
        available: available,
        // A save in flight keeps its optimistic list.
        muted: state.saving || d == null
            ? state.muted
            : {
                for (final k in _clean(d.mutedKinds))
                  if (available.contains(k)) k,
              },
        saving: state.saving,
        saveFailed: state.saveFailed,
        refreshing: c.refreshing,
        fetchedAt: c.fetchedAt,
        error: c.error,
        rechecking: _follow.rechecking,
      ),
    );
    if (follow) {
      unawaited(
        _follow.run(notificationPrefsPath, () {
          if (!isClosed) {
            emit(
              NotificationPrefsState(
                loaded: true,
                hasData: state.hasData,
                available: state.available,
                muted: state.muted,
                saving: state.saving,
                saveFailed: state.saveFailed,
                refreshing: state.refreshing,
                fetchedAt: state.fetchedAt,
                error: state.error,
              ),
            );
          }
        }),
      );
    }
    unawaited(_syncScope());
  }

  /// Follows a scope the re-check changed, so the money kind goes away at once.
  Future<void> _syncScope() async {
    final e = await _keyring.byId(_entryId);
    if (isClosed || e == null || e.scope == _scope) return;
    _scope = e.scope;
    final available = _clean(state.available);
    emit(
      NotificationPrefsState(
        loaded: state.loaded,
        hasData: state.hasData,
        available: available,
        muted: {
          for (final k in state.muted)
            if (available.contains(k)) k,
        },
        saving: state.saving,
        saveFailed: state.saveFailed,
        refreshing: state.refreshing,
        fetchedAt: state.fetchedAt,
        error: state.error,
        rechecking: state.rechecking,
      ),
    );
  }

  /// Mutes or unmutes [k] and sends the whole list.
  Future<void> toggle(FamilyNotificationKind k, {required bool muted}) async {
    if (isClosed || state.saving || !state.available.contains(k)) return;
    final before = state.muted;
    final next = {...before};
    muted ? next.add(k) : next.remove(k);
    final list = [
      for (final a in state.available)
        if (next.contains(a)) a,
    ];
    emit(state.copy(muted: next, saving: true, saveFailed: false));
    var ok = false;
    try {
      final token = await _keyring.token(_entryId);
      if (token != null) {
        try {
          final r = await _api.setPrefs(token, list);
          if (!isClosed) {
            emit(
              state.copy(
                muted: {
                  for (final m in _clean(r.mutedKinds))
                    if (state.available.contains(m)) m,
                },
              ),
            );
          }
          ok = true;
        } on ApiException catch (e) {
          if (e.status == 401) await _reads.dropIfUnauthorized(_entryId, token);
          if (e.status == 403) {
            try {
              await _recheck(_entryId);
            } on Object {
              // Counts as unchanged.
            }
          }
        }
      }
    } on Object {
      // Network or decode failure: reverted below.
    }
    if (isClosed) return;
    emit(
      ok
          ? state.copy(saving: false, saveFailed: false)
          : state.copy(muted: before, saving: false, saveFailed: true),
    );
    if (ok) {
      // The cache row follows the new list.
      unawaited(
        _reads
            .refresh(_entryId, notificationPrefsPath, force: true)
            .catchError((Object _) {}),
      );
    }
  }

  @override
  Future<void> close() async {
    await _sub?.cancel();
    return super.close();
  }
}
