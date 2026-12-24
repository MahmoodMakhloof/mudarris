import '../http/api_client.dart';

/// A staff member as `GET /staff` and `PATCH /staff/:id` return it.
class StaffMember {
  StaffMember.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      email = json['email'] as String,
      displayName = json['displayName'] as String,
      role = json['role'] as String,
      permissions = [for (final p in json['permissions'] as List) p as String],
      status = json['status'] as String;

  /// The staff user id.
  final String id;
  final String email;
  final String displayName;

  /// A role key from `apps/api/src/permissions/role-presets.ts` (`owner`, `cashier`, …).
  final String role;
  final List<String> permissions;

  /// `active` or `disabled`.
  final String status;
}

/// The answer of `POST /staff` and `POST /staff/:id/password`. [initialPassword] is shown once to the owner and never logged.
class CreatedStaff {
  CreatedStaff.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      email = json['email'] as String,
      initialPassword = json['initialPassword'] as String;

  final String id;
  final String email;
  final String initialPassword;

  @override
  String toString() => 'CreatedStaff($id, $email, initialPassword: ***)';
}

/// `/staff` (permission `manage_employees`).
class StaffApi {
  StaffApi(this._api);

  final ApiClient _api;

  Future<List<StaffMember>> list() async {
    final r = await _api.send('GET', '/staff');
    return [
      for (final m in r.json! as List)
        StaffMember.fromJson((m as Map).cast<String, dynamic>()),
    ];
  }

  /// Without [permissions] the role's preset applies. `409 email_taken`.
  Future<CreatedStaff> create({
    required String email,
    required String displayName,
    required String role,
    List<String>? permissions,
  }) async {
    final r = await _api.send(
      'POST',
      '/staff',
      json: {
        'email': email,
        'displayName': displayName,
        'role': role,
        'permissions': ?permissions,
      },
    );
    return CreatedStaff.fromJson(r.jsonMap);
  }

  /// A new temporary password for a member who forgot his: the old one stops working, and he is signed out everywhere.
  Future<CreatedStaff> newPassword(String id) async {
    final r = await _api.send('POST', '/staff/$id/password');
    return CreatedStaff.fromJson(r.jsonMap);
  }

  /// [id] is the staff user id. At least one field is required. A real role change without
  /// [permissions] resets permissions to that role's preset. The owner and yourself cannot
  /// be edited (`403 forbidden`).
  Future<StaffMember> update(
    String id, {
    String? role,
    List<String>? permissions,
    String? status,
  }) async {
    if (role == null && permissions == null && status == null) {
      throw ArgumentError('nothing to update');
    }
    final r = await _api.send(
      'PATCH',
      '/staff/$id',
      json: {'role': ?role, 'permissions': ?permissions, 'status': ?status},
    );
    return StaffMember.fromJson(r.jsonMap);
  }
}
