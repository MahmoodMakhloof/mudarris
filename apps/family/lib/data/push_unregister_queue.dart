import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';

import 'keyring_store.dart';
import 'secure.dart';

/// Push unregistrations that have to survive a failed request.
///
/// A removed key must stop getting pushes, but the DELETE can fail (offline is
/// the very case this app is built for). The device token is kept in secure
/// storage under `unreg_<id>` (tokens never go in the DB) until the server
/// answers: success, or `401` (the token is dead, nothing left to unregister).
/// Any other failure keeps it for the next app open ([flush]).
class PushUnregisterQueue {
  PushUnregisterQueue({
    required SecureKv kv,
    required FamilyApi api,
    this.timeout = const Duration(seconds: 10),
  }) : _kv = kv,
       _api = api;

  static const prefix = 'unreg_';

  final SecureKv _kv;
  final FamilyApi _api;
  final Duration timeout;

  Future<void> _chain = Future<void>.value();

  Future<T> _locked<T>(Future<T> Function() f) {
    final run = _chain.then((_) => f());
    _chain = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// Keeps [token] for [id] until its DELETE has been answered.
  Future<void> enqueue(String id, String token) =>
      _kv.write('$prefix$id', token);

  /// Tries every queued unregistration once. Never throws.
  Future<void> flush() => _locked(() async {
    final List<String> ids;
    try {
      ids = [
        for (final k in await _kv.keys())
          if (k.startsWith(prefix)) k.substring(prefix.length),
      ];
    } catch (_) {
      return;
    }
    for (final id in ids) {
      await _try(id);
    }
  });

  /// Tries one queued unregistration (the key that was just removed).
  Future<void> flushOne(String id) => _locked(() => _try(id));

  Future<void> _try(String id) async {
    try {
      final token = await _kv.read('$prefix$id');
      if (token == null) return;
      try {
        await _api.deletePushToken(token).timeout(timeout);
      } on ApiException catch (e) {
        if (e.status != 401) return; // retried on the next open
      }
      await _kv.delete('$prefix$id');
    } catch (_) {
      // Network, timeout, storage: keep it for the next open.
    }
  }

  /// Moves every `key_*` token to the queue. After the database was replaced
  /// no row matches them any more: they could never be used or removed again,
  /// but the server still pushes to them until they are unregistered.
  Future<void> adoptOrphans() => adoptOrphanTokens(_kv);

  /// [adoptOrphans] without an API (the recovery reset has none yet). A
  /// storage failure propagates.
  static Future<void> adoptOrphanTokens(SecureKv kv) async {
    final own = KeyringStore.tokenKey('');
    for (final k in await kv.keys()) {
      if (!k.startsWith(own)) continue;
      final token = await kv.read(k);
      if (token != null) {
        await kv.write('$prefix${k.substring(own.length)}', token);
      }
      await kv.delete(k);
    }
  }
}
