import '../http/api_client.dart';

/// Staff push-token registration (docs/NOTIFICATIONS.md). Tokens are never logged.
class DevicesApi {
  DevicesApi(this._api);

  final ApiClient _api;

  /// `PUT /devices/push-token` -> 204. Always sends `platform: 'android'` (required by the
  /// strict body; ruling P3-12). Call after login, on every FCM token refresh, and after a
  /// password change.
  Future<void> putPushToken(String token, {String? deviceName}) async {
    await _api.send(
      'PUT',
      '/devices/push-token',
      json: {'token': token, 'platform': 'android', 'deviceName': ?deviceName},
    );
  }

  /// `DELETE /devices/push-token` -> 204; an unknown token is a silent no-op.
  Future<void> deletePushToken(String token) async {
    await _api.send('DELETE', '/devices/push-token', json: {'token': token});
  }
}
