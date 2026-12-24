import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/registrations_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';

PendingRegistrationRow registrationRow(
  String id, {
  String name = 'منى سعيد',
  String? phone = '01012345678',
  String parentPhone = '01112345678',
  String areaName = 'مدينة نصر',
  String gradeYear = '2nd_secondary',
  String? exemptionReason,
  String? groupId,
  String submittedAt = '2026-12-01T10:00:00.000Z',
}) => PendingRegistrationRow.fromJson({
  'id': id,
  'name': name,
  'gradeYear': gradeYear,
  'phone': phone,
  'parentPhone': parentPhone,
  'areaName': areaName,
  'exemptionReason': exemptionReason,
  'groupId': groupId,
  'submittedAt': submittedAt,
});

/// A [RegistrationsAccess] over an in-memory list; records every call.
class FakeRegistrationsAccess implements RegistrationsAccess {
  FakeRegistrationsAccess([List<PendingRegistrationRow> initial = const []])
    : rows = [...initial];

  List<PendingRegistrationRow> rows;
  final converted = <(String, StudentDraft)>[];
  final dismissed = <String>[];

  /// Re-emits the lists (after a test changed them directly).
  void notify() => _changes.add(null);
  final _changes = StreamController<void>.broadcast(sync: true);

  List<PendingRegistrationRow> _sorted() =>
      [...rows]..sort((a, b) => b.submittedAt.compareTo(a.submittedAt));

  @override
  Stream<List<PendingRegistrationRow>> watch() async* {
    yield _sorted();
    await for (final _ in _changes.stream) {
      yield _sorted();
    }
  }

  @override
  Future<String> convert(String registrationId, StudentDraft draft) async {
    converted.add((registrationId, draft));
    rows = [
      for (final r in rows)
        if (r.id != registrationId) r,
    ];
    _changes.add(null);
    return 'new-student';
  }

  @override
  Future<void> dismiss(String id) async {
    dismissed.add(id);
    rows = [
      for (final r in rows)
        if (r.id != id) r,
    ];
    _changes.add(null);
  }
}
