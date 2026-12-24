import '../http/api_client.dart';
import 'auth_models.dart';

/// Bounds of every new password (change-password and password reset), as the API checks them.
const int kMinPasswordLength = 8;
const int kMaxPasswordLength = 200;

/// Staff routes of `apps/api/src/auth`.
class StaffAuthApi {
  /// [currentRefreshToken] reads the live refresh token (normally
  /// `StaffTokenManager.refreshToken`); [changePassword] reads it on every attempt.
  StaffAuthApi(this._api, {Future<String?> Function()? currentRefreshToken})
    : _currentRefreshToken = currentRefreshToken;

  final ApiClient _api;
  final Future<String?> Function()? _currentRefreshToken;

  /// `POST /auth/login` -> 200. A wrong email or password is `401 invalid_credentials`.
  Future<StaffSession> login(
    String email,
    String password, {
    String? deviceName,
  }) async {
    final r = await _api.send(
      'POST',
      '/auth/login',
      json: {'email': email, 'password': password, 'deviceName': ?deviceName},
      auth: AuthMode.none,
    );
    return StaffSession.fromJson(r.jsonMap);
  }

  /// `POST /auth/signup` -> 201 (a new tenant with this user as owner). `409 email_taken`.
  /// [acceptTerms] must be true (the server requires `acceptTerms: true`); a false
  /// value fails before any request. [phone] is the teacher's own number, for whoever
  /// runs the platform; it is never on his page.
  Future<StaffSession> signup({
    required String email,
    required String password,
    required String displayName,
    required String teacherName,
    required bool acceptTerms,
    String? phone,
  }) async {
    if (!acceptTerms) {
      throw ArgumentError.value(acceptTerms, 'acceptTerms', 'must be true');
    }
    _checkNewPassword(password);
    final r = await _api.send(
      'POST',
      '/auth/signup',
      json: {
        'email': email,
        'password': password,
        'displayName': displayName,
        'teacherName': teacherName,
        'phone': ?phone,
        'acceptTerms': true,
      },
      auth: AuthMode.none,
    );
    return StaffSession.fromJson(r.jsonMap);
  }

  /// `POST /auth/refresh` -> 200 with a rotated pair. The old refresh token is dead
  /// from here on: persist the new one before using the new access token.
  /// `401 token_reused` / `401 invalid_token` mean the user must log in again.
  Future<TokenPair> refresh(String refreshToken) async {
    final r = await _api.send(
      'POST',
      '/auth/refresh',
      json: {'refreshToken': refreshToken},
      auth: AuthMode.none,
    );
    return TokenPair.fromJson(r.jsonMap);
  }

  /// `POST /auth/logout` -> 204. Pass this device's FCM [pushToken] so the
  /// signed-out phone stops receiving staff pushes (docs/NOTIFICATIONS.md).
  Future<void> logout(String refreshToken, {String? pushToken}) async {
    await _api.send(
      'POST',
      '/auth/logout',
      json: {'refreshToken': refreshToken, 'pushToken': ?pushToken},
      auth: AuthMode.none,
    );
  }

  /// `POST /auth/change-password` -> 204. Keeps the family of the refresh token and
  /// revokes every other session; the server also drops this user's push devices, so
  /// re-register the push token afterwards. `400 wrong_password`; `401 invalid_token`
  /// when the refresh token is not this user's live token.
  ///
  /// Sent with [AuthMode.staff]: an expired access token is refreshed once, and that
  /// refresh rotates the refresh token. The body is therefore rebuilt on every attempt
  /// with the token from `currentRefreshToken` (constructor), falling back to
  /// [refreshToken] when no source was given or it has none.
  Future<void> changePassword({
    required String current,
    required String next,
    required String refreshToken,
  }) async {
    _checkNewPassword(next);
    await _api.send(
      'POST',
      '/auth/change-password',
      jsonBuilder: () async => {
        'currentPassword': current,
        'newPassword': next,
        'refreshToken': (await _currentRefreshToken?.call()) ?? refreshToken,
      },
    );
  }

  /// `GET /auth/me` -> `{sub, tid, role, perms}`.
  Future<Claims> me() async {
    final r = await _api.send('GET', '/auth/me');
    return Claims.fromJson(r.jsonMap);
  }

  /// `POST /auth/password-reset/request` -> always `202 {"status":"sent"}` (no enumeration). False when the answer is
  /// `email_off`: the server sends no mail to anybody yet, so there is no link to wait for.
  Future<bool> requestPasswordReset(String email) async {
    final r = await _api.send(
      'POST',
      '/auth/password-reset/request',
      json: {'email': email},
      auth: AuthMode.none,
    );
    return r.jsonMap['status'] != 'email_off';
  }

  static void _checkNewPassword(String p) {
    if (p.length < kMinPasswordLength || p.length > kMaxPasswordLength) {
      throw ArgumentError(
        'password must be $kMinPasswordLength..$kMaxPasswordLength characters',
      );
    }
  }
}
