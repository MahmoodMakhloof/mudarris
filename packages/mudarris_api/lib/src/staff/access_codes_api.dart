import '../http/api_client.dart';

/// Which family code: the parent's or the student's.
enum AccessScope { parent, student }

/// A student's two active family access codes (formatted `XXXX-XXXX-XXXX`). Secrets: never log.
class AccessCodes {
  AccessCodes.fromJson(Map<String, dynamic> json)
    : parent = json['parent'] as String,
      student = json['student'] as String;

  final String parent;
  final String student;

  @override
  String toString() => 'AccessCodes(***)';
}

/// A family device signed in with one of the student's codes.
///
/// `GET /students/:id/devices` answers in **snake_case** (`device_name`, `last_seen_at`,
/// `revoked_at`), unlike every other route (ruling P3-13).
class FamilyDevice {
  FamilyDevice.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      scope = AccessScope.values.byName(json['scope'] as String),
      deviceName = json['device_name'] as String?,
      lastSeenAt = json['last_seen_at'] as String?,
      revokedAt = json['revoked_at'] as String?;

  final String id;
  final AccessScope scope;
  final String? deviceName;
  final String? lastSeenAt;
  final String? revokedAt;

  bool get isRevoked => revokedAt != null;
}

/// `/students/:id/access-codes` and `/students/:id/devices` (permission `manage_access_codes`).
class AccessCodesApi {
  AccessCodesApi(this._api);

  final ApiClient _api;

  Future<AccessCodes> show(String studentId) async {
    final r = await _api.send('GET', '/students/$studentId/access-codes');
    return AccessCodes.fromJson(r.jsonMap);
  }

  /// Replaces the [scope] code and revokes the devices signed in with the old one. Returns the new code.
  Future<String> rotate(String studentId, AccessScope scope) async {
    final r = await _api.send(
      'POST',
      '/students/$studentId/access-codes/${scope.name}/rotate',
    );
    return r.jsonMap['code'] as String;
  }

  Future<List<FamilyDevice>> devices(String studentId) async {
    final r = await _api.send('GET', '/students/$studentId/devices');
    return [
      for (final d in r.json! as List)
        FamilyDevice.fromJson((d as Map).cast<String, dynamic>()),
    ];
  }

  /// `204`; an unknown or already revoked device is `404 not_found`.
  Future<void> revokeDevice(String studentId, String deviceId) async {
    await _api.send('DELETE', '/students/$studentId/devices/$deviceId');
  }
}
