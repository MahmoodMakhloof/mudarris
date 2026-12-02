import '../http/api_exception.dart';
import '../http/token_provider.dart';
import 'auth_models.dart';

/// Durable home of the rotating refresh token. The app backs it with secure storage
/// (flutter_secure_storage); tests use memory.
abstract class RefreshTokenStore {
  Future<String?> read();
  Future<void> write(String refreshToken);
  Future<void> delete();
}

/// Staff [TokenProvider]: the access token lives in memory only, the refresh token in
/// a [RefreshTokenStore].
///
/// A refresh is single-flight, and the rotated refresh token is written to the store
/// before the new access token is handed out, so a crash can never leave the phone
/// holding only the dead (rotated) token. `token_reused` / `invalid_token` end the
/// session: both tokens are dropped and [onSessionExpired] fires (the outbox is the
/// caller's and is kept). A [NetworkException] during refresh propagates and keeps the
/// session.
///
/// Known limit: if [RefreshTokenStore.write] fails after the server has already
/// rotated the token, the phone still holds the old (rotated) token; the next refresh
/// then gets `token_reused`, the server revokes the whole family, and the user must
/// log in again (the outbox is kept).
class StaffTokenManager implements TokenProvider {
  StaffTokenManager({
    required RefreshTokenStore store,
    required Future<TokenPair> Function(String refreshToken) refresh,
    void Function(ApiException reason)? onSessionExpired,
  }) : _store = store,
       _refresh = refresh,
       _onSessionExpired = onSessionExpired;

  final RefreshTokenStore _store;
  final Future<TokenPair> Function(String refreshToken) _refresh;
  final void Function(ApiException reason)? _onSessionExpired;

  String? _access;
  Future<String?>? _inflight;

  /// Bumped by [setSession] and [clear] so a refresh that started earlier cannot
  /// overwrite a newer session (or resurrect a cleared one).
  int _generation = 0;

  /// Stores a session from login, signup or refresh: refresh token first, then access.
  Future<void> setSession(TokenPair tokens) async {
    final gen = ++_generation;
    _access = null;
    await _store.write(tokens.refreshToken);
    if (gen == _generation) _access = tokens.accessToken;
  }

  /// Drops both tokens (logout, or a refresh the server refused).
  Future<void> clear() async {
    _generation++;
    _access = null;
    await _store.delete();
  }

  /// The current refresh token, e.g. for logout or change-password.
  Future<String?> refreshToken() => _store.read();

  @override
  Future<String?> accessToken() async => _access;

  @override
  Future<String?> refreshAfter401() =>
      _inflight ??= _doRefresh().whenComplete(() => _inflight = null);

  Future<String?> _doRefresh() async {
    final gen = _generation;
    final current = await _store.read();
    if (current == null || gen != _generation) return null;
    final TokenPair next;
    try {
      next = await _refresh(current);
    } on ApiException catch (e) {
      if (e.status == 401 && gen == _generation) {
        await clear();
        _onSessionExpired?.call(e);
        return null;
      }
      rethrow;
    }
    if (gen != _generation) return null;
    await _store.write(next.refreshToken);
    if (gen != _generation) return null;
    _access = next.accessToken;
    return next.accessToken;
  }
}
