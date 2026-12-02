import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';

import '../secure/secure_kv.dart';

/// The signed-in staff session, in secure storage under the `session_` prefix:
/// the rotating refresh token, the user and tenant, the device's FCM push token,
/// and (so the app opens offline) the last `/auth/me` claims and the
/// must-change-password flag. The access token is never stored (memory only).
class SessionStore implements RefreshTokenStore {
  SessionStore(this._kv);

  final SecureKv _kv;

  static const prefix = 'session_';
  static const refreshTokenKey = '${prefix}refresh_token';
  static const userKey = '${prefix}user';
  static const tenantKey = '${prefix}tenant';
  static const pushTokenKey = '${prefix}push_token';
  static const claimsKey = '${prefix}claims';
  static const mustChangeKey = '${prefix}must_change_password';

  // ---------------------------------------------------------------- refresh token

  @override
  Future<String?> read() => _kv.read(refreshTokenKey);

  @override
  Future<void> write(String refreshToken) =>
      _kv.write(refreshTokenKey, refreshToken);

  @override
  Future<void> delete() => _kv.delete(refreshTokenKey);

  // ---------------------------------------------------------------- identity

  Future<void> saveIdentity(StaffUser user, TenantRef tenant) async {
    await _kv.write(
      userKey,
      jsonEncode({
        'id': user.id,
        'email': user.email,
        'displayName': user.displayName,
      }),
    );
    await _kv.write(
      tenantKey,
      jsonEncode({'id': tenant.id, 'displayName': tenant.displayName}),
    );
  }

  Future<StaffUser?> user() async => _decode(userKey, StaffUser.fromJson);

  Future<TenantRef?> tenant() async => _decode(tenantKey, TenantRef.fromJson);

  Future<void> saveClaims(Claims c) => _kv.write(
    claimsKey,
    jsonEncode({
      'sub': c.userId,
      'tid': c.tenantId,
      'role': c.role,
      'perms': c.perms,
    }),
  );

  Future<void> clearClaims() => _kv.delete(claimsKey);

  Future<Claims?> claims() async => _decode(claimsKey, Claims.fromJson);

  Future<void> setMustChangePassword(bool value) =>
      value ? _kv.write(mustChangeKey, '1') : _kv.delete(mustChangeKey);

  Future<bool> mustChangePassword() async =>
      (await _kv.read(mustChangeKey)) == '1';

  // ---------------------------------------------------------------- push token

  /// The device's FCM token. It belongs to the phone, not the session, so it
  /// survives [clearSession] and is sent with logout (docs/NOTIFICATIONS.md).
  Future<String?> pushToken() => _kv.read(pushTokenKey);

  Future<void> setPushToken(String token) => _kv.write(pushTokenKey, token);

  // ---------------------------------------------------------------- lifecycle

  /// Logout: drops the session, keeps the device push token.
  Future<void> clearSession() async {
    for (final k in [
      refreshTokenKey,
      userKey,
      tenantKey,
      claimsKey,
      mustChangeKey,
    ]) {
      await _kv.delete(k);
    }
  }

  Future<T?> _decode<T>(
    String key,
    T Function(Map<String, Object?>) fromJson,
  ) async {
    final raw = await _kv.read(key);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map<String, Object?> ? fromJson(j) : null;
    } on FormatException {
      return null;
    }
  }
}

/// `local_prefs` keys (in the tenant DB) written by the session layer.
abstract final class SessionPrefKeys {
  /// Display name of the user whose session the tenant DB holds (`sync_state.user_id`),
  /// for the "another user has unsent work" refusal.
  static const userDisplayName = 'session_user_display_name';

  /// JSON `{"at": <epochMs>, "lost": <int|null>}` written when `openTenantDb` had to
  /// recover from an unreadable file. Task 15 shows the one-time notice and deletes it.
  static const dbRecoveryNotice = 'db_recovery_notice';
}
