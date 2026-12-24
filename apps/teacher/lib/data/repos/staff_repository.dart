import 'package:mudarris_api/mudarris_api.dart';

/// What the staff pages need (online only, `manage_employees`); widget tests fake it.
abstract interface class StaffAccess {
  Future<List<StaffMember>> list();

  /// The result carries the initial password: the caller shows it once and drops it.
  Future<CreatedStaff> create({
    required String email,
    required String displayName,
    required String role,
    List<String>? permissions,
  });

  /// Role, permissions and `status` (`active` / `disabled`) go through here.
  Future<StaffMember> update(
    String id, {
    String? role,
    List<String>? permissions,
    String? status,
  });

  /// For a member who forgot his: a temporary password, shown once like the first one.
  Future<CreatedStaff> newPassword(String id);

  /// Who did what, newest first; [before] is the `next` of the page before.
  Future<ActivityPage> activity({String? before, String? actor, String? topic});
}

/// [StaffAccess] over the REST API.
class StaffRepository implements StaffAccess {
  StaffRepository(this._api, this._activity);

  final StaffApi _api;
  final ActivityApi _activity;

  @override
  Future<List<StaffMember>> list() => _api.list();

  @override
  Future<CreatedStaff> create({
    required String email,
    required String displayName,
    required String role,
    List<String>? permissions,
  }) => _api.create(
    email: email,
    displayName: displayName,
    role: role,
    permissions: permissions,
  );

  @override
  Future<StaffMember> update(
    String id, {
    String? role,
    List<String>? permissions,
    String? status,
  }) => _api.update(id, role: role, permissions: permissions, status: status);

  @override
  Future<CreatedStaff> newPassword(String id) => _api.newPassword(id);

  @override
  Future<ActivityPage> activity({
    String? before,
    String? actor,
    String? topic,
  }) => _activity.list(before: before, actor: actor, topic: topic);
}
