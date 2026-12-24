import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/access_codes_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';

Map<String, dynamic> studentJson(
  String id, {
  String name = 'أحمد علي',
  String? phone,
  String? parentName,
  String? parentPhone,
  String cardCode = 'ABCD2345',
  String? groupId,
  String? familyId,
  String status = 'active',
  String? notes,
}) => {
  'id': id,
  'name': name,
  'cardCode': cardCode,
  'phone': phone,
  'parentName': parentName,
  'parentPhone': parentPhone,
  'groupId': groupId,
  'discountType': 'none',
  'discountValue': '0.00',
  'discountIsPercent': true,
  'exemptionReason': null,
  'familyId': familyId,
  'isPrivate': false,
  'customMonthlyFee': null,
  'privateSchedule': null,
  'status': status,
  'notes': notes,
  'joinDate': '2026-12-01',
  'deletedAt': null,
  'updatedAt': '2026-12-01T00:00:00.000Z',
};

StudentEntry studentEntry(
  String id, {
  bool pending = false,
  String name = 'أحمد علي',
  String? familyId,
  String? parentPhone,
  String? groupId,
}) => StudentEntry(
  StudentRow.fromJson(
    studentJson(
      id,
      name: name,
      familyId: familyId,
      parentPhone: parentPhone,
      groupId: groupId,
    ),
  ),
  pending: pending,
);

/// A [StudentsAccess] over an in-memory list; records every call.
class FakeStudentsAccess implements StudentsAccess {
  FakeStudentsAccess([List<StudentEntry> initial = const []])
    : entries = [...initial];

  List<StudentEntry> entries;
  final _changes = StreamController<void>.broadcast(sync: true);
  final created = <StudentDraft>[];
  final patches = <(String, Map<String, dynamic>)>[];
  final patchKeys = <Set<String>?>[];
  final deleted = <String>[];
  final links = <(String, String)>[];

  Stream<T> _live<T>(T Function() read) async* {
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  @override
  Stream<List<StudentEntry>> watch({
    String? groupId,
    String query = '',
    StudentStatus? status,
  }) => _live(
    () => [
      for (final e in entries)
        if ((groupId == null || e.student.groupId == groupId) &&
            (status == null || e.student.status == status) &&
            (query.isEmpty ||
                normalizeArabic(
                  e.student.name,
                ).contains(normalizeArabic(query)) ||
                e.student.cardCode.contains(query.trim().toUpperCase())))
          e,
    ],
  );

  @override
  Stream<Map<String, int>> watchCounts() => _live(() {
    final out = <String, int>{};
    for (final e in entries) {
      final g = e.student.groupId;
      if (g == null || e.student.status != StudentStatus.active) continue;
      out[g] = (out[g] ?? 0) + 1;
    }
    return out;
  });

  @override
  Stream<StudentEntry?> watchOne(String id) => _live(() {
    for (final e in entries) {
      if (e.student.id == id) return e;
    }
    return null;
  });

  @override
  Future<String> create(StudentDraft draft) async {
    created.add(draft);
    return 'new-id';
  }

  @override
  Future<void> patch(
    String id,
    Map<String, dynamic> fields, {
    Set<String>? exemptionKeys,
  }) async {
    patches.add((id, fields));
    patchKeys.add(exemptionKeys);
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    entries = [
      for (final e in entries)
        if (e.student.id != id) e,
    ];
    _changes.add(null);
  }

  /// The students erased for good, besides [deleted].
  final List<String> erased = [];

  @override
  Future<void> erase(String id) async {
    erased.add(id);
    entries = [
      for (final e in entries)
        if (e.student.id != id) e,
    ];
    _changes.add(null);
  }

  @override
  Future<List<StudentRow>> siblings(String familyId) async => [
    for (final e in entries)
      if (e.student.familyId == familyId) e.student,
  ];

  @override
  Future<void> linkSibling(String a, String b) async {
    links.add((a, b));
    final fam = 'fam-${links.length}';
    entries = [
      for (final e in entries)
        if (e.student.id == a || e.student.id == b)
          StudentEntry(
            StudentRow.fromJson({
              ...e.student.raw,
              'familyId': e.student.familyId ?? fam,
            }),
            pending: true,
          )
        else
          e,
    ];
    _changes.add(null);
  }
}

class FakeAccessCodes implements AccessCodesAccess {
  FakeAccessCodes({
    this.parent = 'AAAA-BBBB-CCCC',
    this.student = 'DDDD-EEEE-FFFF',
    List<FamilyDevice>? devices,
  }) : devs = devices ?? [];

  String parent;
  String student;
  List<FamilyDevice> devs;
  Object? error;

  /// Fails only the devices call.
  Object? devicesError;
  final rotated = <AccessScope>[];
  final revoked = <String>[];

  /// The guardian's consent of every student; null while nobody is asked.
  String? consentStatus;
  String? guardianName;
  Set<String> withoutConsent = {};
  Object? consentError;
  final recorded = <({bool given, String? guardianName})>[];

  StudentConsent _consent() => StudentConsent.fromJson({
    'asked': consentStatus != null,
    'status': consentStatus ?? 'none',
    'at': consentStatus == null || consentStatus == 'none'
        ? null
        : '2026-12-24T05:00:00.000Z',
    'source': consentStatus == null || consentStatus == 'none' ? null : 'paper',
    'guardianName': guardianName,
  });

  @override
  Future<StudentConsent> consent(String studentId) async {
    if (consentError != null) throw consentError!;
    return _consent();
  }

  @override
  Future<StudentConsent> recordConsent(
    String studentId, {
    required bool given,
    String? guardianName,
  }) async {
    if (consentError != null) throw consentError!;
    recorded.add((given: given, guardianName: guardianName));
    consentStatus = given ? 'given' : 'withdrawn';
    this.guardianName = guardianName;
    return _consent();
  }

  @override
  Future<MissingConsents> missingConsents() async {
    if (consentError != null) throw consentError!;
    return MissingConsents.fromJson({
      'asked': consentStatus != null,
      'total': 10,
      'missing': withoutConsent.toList(),
    });
  }

  @override
  Future<AccessCodes> codes(String studentId) async {
    if (error != null) throw error!;
    return AccessCodes.fromJson({'parent': parent, 'student': student});
  }

  @override
  Future<String> rotate(String studentId, AccessScope scope) async {
    rotated.add(scope);
    final n = scope == AccessScope.parent ? 'NEWP-NEWP-NEWP' : 'NEWS-NEWS-NEWS';
    if (scope == AccessScope.parent) {
      parent = n;
    } else {
      student = n;
    }
    return n;
  }

  @override
  Future<List<FamilyDevice>> devices(String studentId) async {
    if (error != null) throw error!;
    if (devicesError != null) throw devicesError!;
    return devs;
  }

  @override
  Future<void> revoke(String studentId, String deviceId) async {
    revoked.add(deviceId);
    devs = [
      for (final d in devs)
        if (d.id != deviceId) d,
    ];
  }
}

FamilyDevice device(
  String id, {
  String scope = 'parent',
  String? name = 'Pixel',
}) => FamilyDevice.fromJson({
  'id': id,
  'scope': scope,
  'device_name': name,
  'last_seen_at': '2026-12-01T09:30:00.000Z',
  'revoked_at': null,
});
