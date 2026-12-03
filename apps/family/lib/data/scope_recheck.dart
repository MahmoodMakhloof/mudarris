import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';

import 'keyring_store.dart';

/// Asks the server once which scope a code has now and follows it (P4-15d):
/// a family body that no longer decodes may mean the code was re-issued with
/// the other scope. One service for the whole app, so every screen that calls
/// it (the shell's tabs, the inbox, the prefs page) tells every live shell
/// through [changed].
class ScopeRechecker {
  ScopeRechecker({required KeyringStore keyring, required FamilyApi api})
    : _keyring = keyring,
      _api = api;

  final KeyringStore _keyring;
  final FamilyApi _api;
  final _changed = StreamController<String>.broadcast(sync: true);

  /// The entry ids whose stored scope changed.
  Stream<String> get changed => _changed.stream;

  /// Never drops the key. Returns true when the stored scope changed.
  Future<bool> recheck(String entryId) async {
    final entry = await _keyring.byId(entryId);
    if (entry == null) return false;
    try {
      final token = await _keyring.token(entryId);
      if (token == null) return false;
      final r = await _api.get(token, '/family/me');
      final scope = FamilyScope.decode(r.body?['scope']);
      if (scope == entry.scope || scope == FamilyScope.unknown) return false;
      final changed = await _keyring.updateScope(entryId, scope);
      if (changed && !_changed.isClosed) _changed.add(entryId);
      return changed;
    } on Object {
      return false;
    }
  }

  void dispose() => unawaited(_changed.close());
}
