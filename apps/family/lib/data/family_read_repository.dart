import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';

import 'etag_cache.dart';
import 'keyring_store.dart';
import 'push_unregister_queue.dart';

/// A key was removed because the server answered `401` (or its token vanished).
class KeyDropped {
  const KeyDropped(
    this.entryId,
    this.studentName,
    this.tenantName, {
    this.expired = false,
  });
  final String entryId;
  final String studentName;
  final String tenantName;

  /// The server said `401` (the code was re-issued or revoked): the user is
  /// told, with a way to scan again. False for a removal the user asked for.
  final bool expired;
}

enum FamilyReadErrorKind {
  network,
  rateLimited,
  server,
  forbidden,
  unauthorized,
  decode,
  other,
}

/// Why the last refresh failed. Never drops a key by itself (only a 401 does).
class FamilyReadError {
  const FamilyReadError(this.kind, {this.status, this.code});
  final FamilyReadErrorKind kind;
  final int? status;
  final String? code;

  @override
  String toString() => 'FamilyReadError($kind, $status, $code)';
}

class Cached<T> {
  const Cached({
    this.data,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
  });
  final T? data;
  final DateTime? fetchedAt;
  final bool refreshing;
  final FamilyReadError? error;
}

class _Status {
  bool refreshing = false;
  FamilyReadError? error;
}

/// Read-through cache over `GET /family/*`: cache first, then the network.
///
/// - one in-flight refresh per (entry, URL); a refresh within [minInterval] of the
///   last one is skipped unless `force`;
/// - `200` stores body and ETag, `304` only touches `fetched_at` (the ETag held is
///   kept), an error never stores anything;
/// - `401` removes that key's local state only (no network call, P4-3) and emits
///   [KeyDropped]; no other key is touched. Any other failure keeps the cache.
class FamilyReadRepository {
  FamilyReadRepository({
    required FamilyApi api,
    required KeyringStore keyring,
    required EtagCache cache,
    DateTime Function()? clock,
    this.minInterval = const Duration(seconds: 10),
    PushUnregisterQueue? unregister,
  }) : _unregister = unregister,
       _api = api,
       _keyring = keyring,
       _cache = cache,
       _clock = clock ?? DateTime.now;

  final FamilyApi _api;
  final KeyringStore _keyring;
  final EtagCache _cache;
  final PushUnregisterQueue? _unregister;
  final DateTime Function() _clock;
  final Duration minInterval;

  final _inFlight = <String, Future<void>>{};
  final _last = <String, DateTime>{};
  final _status = <String, _Status>{};
  final _dropping = <String, Future<void>>{};
  final _droppedCtl = StreamController<KeyDropped>.broadcast(sync: true);
  final _changes = StreamController<String>.broadcast();
  final _watchers = <StreamController<dynamic>>{};

  Stream<KeyDropped> get dropped => _droppedCtl.stream;

  static String _id(String entryId, String key) => '$entryId\u0000$key';

  /// The cache, then every change. Subscribing triggers a (non-forced) refresh.
  Stream<Cached<T>> watch<T>(
    String entryId,
    String path,
    T Function(Map<String, dynamic>) decode, {
    Map<String, String>? query,
  }) {
    final key = cacheKey(path, query);
    final id = _id(entryId, key);
    late final StreamController<Cached<T>> ctl;
    StreamSubscription<String>? sub;
    var emitting = Future<void>.value();

    Future<void> emit() async {
      if (ctl.isClosed) return;
      final row = await _cache.read(entryId, key);
      final st = _status[id];
      T? data;
      FamilyReadError? error = st?.error;
      if (row != null) {
        try {
          data = decode(row.body);
        } on Object {
          error = const FamilyReadError(FamilyReadErrorKind.decode);
        }
      }
      if (!ctl.isClosed) {
        ctl.add(
          Cached<T>(
            data: data,
            fetchedAt: row?.fetchedAt,
            refreshing: st?.refreshing ?? false,
            error: error,
          ),
        );
      }
    }

    ctl = StreamController<Cached<T>>(
      onListen: () {
        sub = _changes.stream.where((c) => c == id).listen((_) {
          emitting = emitting.then((_) => emit());
        });
        emitting = emitting.then((_) => emit());
        unawaited(
          refresh(entryId, path, query: query).catchError((Object _) {}),
        );
      },
      onCancel: () {
        _watchers.remove(ctl);
        return sub?.cancel();
      },
    );
    _watchers.add(ctl);
    return ctl.stream;
  }

  Future<void> refresh(
    String entryId,
    String path, {
    Map<String, String>? query,
    bool force = false,
  }) {
    final key = cacheKey(path, query);
    final id = _id(entryId, key);
    final running = _inFlight[id];
    if (running != null) return running;
    final last = _last[id];
    if (!force && last != null && _clock().difference(last) < minInterval) {
      return Future.value();
    }
    final f = _run(entryId, path, query, key, id).whenComplete(() {
      _inFlight.remove(id);
    });
    _inFlight[id] = f;
    return f;
  }

  void _notify(String id) {
    if (!_changes.isClosed) _changes.add(id);
  }

  Future<void> _run(
    String entryId,
    String path,
    Map<String, String>? query,
    String key,
    String id,
  ) async {
    final st = _status.putIfAbsent(id, _Status.new);
    st.refreshing = true;
    _notify(id);
    try {
      final entry = await _keyring.byId(entryId);
      if (entry == null) return;
      // Student keys never read money, whatever the caller asks.
      if (entry.scope == FamilyScope.student && path == '/family/money') {
        st.error = const FamilyReadError(
          FamilyReadErrorKind.forbidden,
          status: 403,
          code: 'forbidden_scope',
        );
        return;
      }
      final token = await _keyring.token(entryId);
      if (token == null) {
        await _drop(entry);
        return;
      }
      final cached = await _cache.read(entryId, key);
      final FamilyResponse r;
      try {
        r = await _api.get(
          token,
          path,
          query: query,
          ifNoneMatch: cached?.etag,
        );
      } on ApiException catch (e) {
        if (e.status == 401) {
          // A 401 belongs to the token that was sent. If a re-redeem replaced
          // it meanwhile, the key is valid: leave it alone.
          if (await _keyring.token(entryId) == token) await _drop(entry);
          return;
        }
        // A 404 means the resource is gone (a released result hidden again):
        // nothing stale stays on the device.
        if (e.status == 404) await _cache.delete(entryId, key);
        st.error = FamilyReadError(
          e.status == 429
              ? FamilyReadErrorKind.rateLimited
              : e.status == 403
              ? FamilyReadErrorKind.forbidden
              : e.status >= 500
              ? FamilyReadErrorKind.server
              : FamilyReadErrorKind.other,
          status: e.status,
          code: e.code,
        );
        return;
      } on NetworkException {
        st.error = const FamilyReadError(FamilyReadErrorKind.network);
        return;
      } on FormatException {
        st.error = const FamilyReadError(FamilyReadErrorKind.decode);
        return;
      }
      // The key may have been dropped while this was in flight: write nothing.
      if (await _keyring.byId(entryId) == null) return;
      final now = _clock();
      if (r.notModified) {
        if (cached == null) {
          st.error = const FamilyReadError(
            FamilyReadErrorKind.other,
            status: 304,
          );
          return;
        }
        await _cache.touch(entryId, key, now);
      } else {
        final body = r.body;
        if (body == null) {
          st.error = const FamilyReadError(FamilyReadErrorKind.decode);
          return;
        }
        await _cache.write(entryId, key, body, r.etag, now);
      }
      _last[id] = now;
      st.error = null;
    } catch (_) {
      st.error = const FamilyReadError(FamilyReadErrorKind.other);
    } finally {
      st.refreshing = false;
      _notify(id);
    }
  }

  /// A `401` seen by a caller that sent [sentToken] itself (a write, a direct
  /// read): drops that key, and only that one, unless a re-redeem replaced the
  /// token meanwhile (same rule as the cached reads).
  Future<void> dropIfUnauthorized(String entryId, String sentToken) async {
    final entry = await _keyring.byId(entryId);
    if (entry == null) return;
    if (await _keyring.token(entryId) == sentToken) await _drop(entry);
  }

  /// The user removes one key (settings). The same local cleanup as a 401
  /// drop (token, cache rows, push registration, LAN credentials, the child
  /// group when it empties), then `DELETE /family/push-token` with that key's
  /// token. With an unregister queue the token is parked in secure storage
  /// once the drop succeeded, so a failed DELETE is retried on the next app open until the
  /// server answers or says `401`; without one it is a single best effort
  /// (P4-3). Watchers are not told "expired"; [dropped] still fires so the
  /// shell, inbox and unseen totals refresh.
  Future<void> removeKey(String entryId) async {
    final entry = await _keyring.byId(entryId);
    if (entry == null) return;
    String? token;
    try {
      token = await _keyring.token(entryId);
    } catch (_) {}
    final queue = _unregister;
    // Local first: a slow or hanging network never holds the removal. If the
    // drop throws the key is still live, so nothing is queued or sent.
    await _drop(entry, expired: false);
    var queued = false;
    if (token != null && queue != null) {
      try {
        await queue.enqueue(entryId, token);
        queued = true;
      } catch (_) {}
    }
    if (token == null) return;
    if (queued) {
      unawaited(queue!.flushOne(entryId));
    } else {
      unawaited(
        _api.deletePushToken(token).then<void>((_) {}, onError: (_) {}),
      );
    }
  }

  /// Removes one key's local state (token, cache rows, LAN credentials) and
  /// announces it, once, however many requests saw the 401. No network call.
  /// [expired] marks open watchers `unauthorized` (a 401); a manual remove
  /// passes false.
  Future<void> _drop(KeyEntry entry, {bool expired = true}) {
    final running = _dropping[entry.entryId];
    if (running != null) return running;
    final f = () async {
      await _keyring.remove(entry.entryId);
      final prefix = '${entry.entryId}\u0000';
      for (final id
          in _status.keys.where((k) => k.startsWith(prefix)).toList()) {
        if (expired) {
          _status[id]!.error = const FamilyReadError(
            FamilyReadErrorKind.unauthorized,
            status: 401,
          );
        }
        _notify(id);
      }
      if (!_droppedCtl.isClosed) {
        _droppedCtl.add(
          KeyDropped(
            entry.entryId,
            entry.studentName,
            entry.tenantName,
            expired: expired,
          ),
        );
      }
    }();
    _dropping[entry.entryId] = f;
    return f.whenComplete(() {
      // Success or failure: a later 401 starts a fresh drop (a failed one is retried).
      _dropping.remove(entry.entryId);
    });
  }

  Future<void> dispose() async {
    for (final w in _watchers.toList()) {
      unawaited(w.close());
    }
    _watchers.clear();
    // Not awaited: a broadcast close completes only when listeners cancel.
    unawaited(_droppedCtl.close());
    unawaited(_changes.close());
  }
}
