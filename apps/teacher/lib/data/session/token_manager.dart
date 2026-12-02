import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';

import 'session_store.dart';

/// What the token layer tells the app.
sealed class AuthEvent {
  const AuthEvent();
}

/// The server refused the refresh token (`token_reused` or `invalid_token` from
/// `POST /auth/refresh`): the user must log in again. Tokens are already cleared;
/// the outbox is never touched here.
final class SessionExpired extends AuthEvent {
  const SessionExpired(this.reason);

  /// The API error code of the refused refresh.
  final String reason;

  @override
  bool operator ==(Object other) =>
      other is SessionExpired && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;

  @override
  String toString() => 'SessionExpired($reason)';
}

/// The app's [TokenProvider]: `StaffTokenManager` (single-flight refresh, rotated
/// refresh token persisted before the access token is handed out) over the
/// [SessionStore], plus an [events] stream for session expiry.
class TokenManager implements TokenProvider {
  TokenManager({
    required SessionStore store,
    required Future<TokenPair> Function(String refreshToken) refresh,
  }) {
    _inner = StaffTokenManager(
      store: store,
      refresh: refresh,
      onSessionExpired: (e) => _events.add(SessionExpired(e.code)),
    );
  }

  late final StaffTokenManager _inner;
  // Synchronous: listeners see the expiry before the refresh call returns `null`.
  final _events = StreamController<AuthEvent>.broadcast(sync: true);

  Stream<AuthEvent> get events => _events.stream;

  /// Stores a session from login or signup: refresh token first, then access.
  Future<void> setSession(TokenPair tokens) => _inner.setSession(tokens);

  /// Drops both tokens locally (no server call).
  Future<void> clear() => _inner.clear();

  /// The live refresh token. `StaffAuthApi.changePassword` reads it on every attempt.
  Future<String?> refreshToken() => _inner.refreshToken();

  @override
  Future<String?> accessToken() => _inner.accessToken();

  @override
  Future<String?> refreshAfter401() => _inner.refreshAfter401();

  /// The access token, refreshing first when none is held (cold start: the access
  /// token is memory-only, so the first staff call would otherwise 401). `null` when
  /// the session is gone. Throws [NetworkException] when offline.
  Future<String?> ensureAccess() async =>
      (await accessToken()) ?? await refreshAfter401();

  Future<void> dispose() => _events.close();
}

/// The staff client graph, wired once.
///
/// The refresh call goes through a bare client (no token provider, so a refresh
/// can never recurse), and `StaffAuthApi` reads the live refresh token on every
/// change-password attempt (Task 4 review: the body must not carry a token the
/// automatic refresh has just rotated).
class StaffClients {
  StaffClients._(this.api, this.auth, this.tokens, this.devices);

  factory StaffClients.build({
    required Uri baseUrl,
    required http.Client http,
    required SessionStore store,
  }) {
    final bare = ApiClient(baseUrl: baseUrl, http: http);
    final tokens = TokenManager(
      store: store,
      refresh: StaffAuthApi(bare).refresh,
    );
    final api = ApiClient(baseUrl: baseUrl, http: http, tokens: tokens);
    final auth = StaffAuthApi(api, currentRefreshToken: tokens.refreshToken);
    return StaffClients._(api, auth, tokens, DevicesApi(api));
  }

  final ApiClient api;
  final StaffAuthApi auth;
  final TokenManager tokens;
  final DevicesApi devices;
}
