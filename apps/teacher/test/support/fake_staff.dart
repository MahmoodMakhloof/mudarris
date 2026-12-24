import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/staff_repository.dart';

const staffUuid1 = '00000000-0000-4000-8000-0000000000d1';
const staffUuid2 = '00000000-0000-4000-8000-0000000000d2';
const staffUuid3 = '00000000-0000-4000-8000-0000000000d3';

StaffMember member(
  String id, {
  String role = 'cashier',
  String name = 'منى',
  List<String> perms = const ['view_students'],
  String status = 'active',
}) => StaffMember.fromJson({
  'id': id,
  'email': '$name@x.test',
  'displayName': name,
  'role': role,
  'permissions': perms,
  'status': status,
});

class CreateCall {
  CreateCall(this.email, this.displayName, this.role, this.permissions);
  final String email;
  final String displayName;
  final String role;
  final List<String>? permissions;
}

class UpdateCall {
  UpdateCall(this.id, this.role, this.permissions, this.status);
  final String id;
  final String? role;
  final List<String>? permissions;
  final String? status;
}

class FakeStaffAccess implements StaffAccess {
  FakeStaffAccess([List<StaffMember>? members]) : members = members ?? [];

  List<StaffMember> members;
  final creates = <CreateCall>[];
  final updates = <UpdateCall>[];

  /// Who was given a new password.
  final resets = <String>[];
  int lists = 0;
  Object? listError;
  Object? createError;
  Object? updateError;
  String password = 'Xk7mPq2Rtz';

  @override
  Future<List<StaffMember>> list() async {
    lists++;
    if (listError != null) throw listError!;
    return List.of(members);
  }

  @override
  Future<CreatedStaff> create({
    required String email,
    required String displayName,
    required String role,
    List<String>? permissions,
  }) async {
    creates.add(CreateCall(email, displayName, role, permissions));
    if (createError != null) throw createError!;
    return CreatedStaff.fromJson({
      'id': staffUuid3,
      'email': email,
      'initialPassword': password,
    });
  }

  /// The log, newest first; filtered and cut in pages of [activityPage] like the server's.
  List<ActivityEntry> log = [];
  int activityPage = 30;
  Object? activityError;

  /// Each request for the log: who and what it asked for.
  final activityAsks = <({String? before, String? actor, String? topic})>[];

  @override
  Future<ActivityPage> activity({
    String? before,
    String? actor,
    String? topic,
  }) async {
    activityAsks.add((before: before, actor: actor, topic: topic));
    if (activityError != null) throw activityError!;
    var all = [
      for (final e in log)
        if ((actor == null || e.actorId == actor) &&
            (topic == null || e.topic == topic))
          e,
    ];
    if (before != null) {
      all = all.sublist(all.indexWhere((e) => e.id == before) + 1);
    }
    final page = all.take(activityPage).toList();
    return ActivityPage.of(
      page,
      all.length > page.length ? page.last.id : null,
    );
  }

  @override
  Future<CreatedStaff> newPassword(String id) async {
    resets.add(id);
    if (updateError != null) throw updateError!;
    return CreatedStaff.fromJson({
      'id': id,
      'email': members.firstWhere((m) => m.id == id).email,
      'initialPassword': password,
    });
  }

  @override
  Future<StaffMember> update(
    String id, {
    String? role,
    List<String>? permissions,
    String? status,
  }) async {
    updates.add(UpdateCall(id, role, permissions, status));
    if (updateError != null) throw updateError!;
    final i = members.indexWhere((m) => m.id == id);
    final old = members[i];
    final next = StaffMember.fromJson({
      'id': old.id,
      'email': old.email,
      'displayName': old.displayName,
      'role': role ?? old.role,
      'permissions': permissions ?? old.permissions,
      'status': status ?? old.status,
    });
    members[i] = next;
    return next;
  }
}
