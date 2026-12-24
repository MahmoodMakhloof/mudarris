import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/outbox.dart';
import 'groups_repository.dart';
import 'students_repository.dart';

export 'registrations_specs.dart' show registrationSpecs;

/// What the registrations inbox needs; widget tests fake it.
abstract interface class RegistrationsAccess {
  /// Waiting registrations, newest first.
  Stream<List<PendingRegistrationRow>> watch();

  /// Enqueues `pending_registration.convert`: the registration becomes the
  /// student described by [draft]. Returns the new student's id.
  Future<String> convert(String registrationId, StudentDraft draft);

  /// Enqueues `pending_registration.dismiss`.
  Future<void> dismiss(String id);
}

/// The registration is no longer on this phone (converted or dismissed already).
class RegistrationGone implements Exception {
  const RegistrationGone();

  @override
  String toString() => 'RegistrationGone';
}

/// The student form's starting point for [r]: name, phones and exemption reason.
StudentDraft draftFromRegistration(PendingRegistrationRow r) => StudentDraft(
  name: r.name,
  phone: r.phone,
  parentPhone: r.parentPhone,
  exemptionReason: r.exemptionReason,
);

/// The group a request starts in: the one asked for while it is there, or the only one of its grade.
String? groupForRegistration(
  PendingRegistrationRow r,
  Iterable<GroupEntry> groups,
) {
  final ofGrade = [
    for (final g in groups)
      if (g.group.status == GroupStatus.active &&
          g.group.gradeYear == r.gradeYear)
        g.group.id,
  ];
  if (ofGrade.contains(r.groupId)) return r.groupId;
  return ofGrade.length == 1 ? ofGrade.single : null;
}

/// Whoever asks, as a student who is not there yet: what a message to his family is written from.
StudentRow applicant(PendingRegistrationRow r) => StudentRow.fromJson({
  'id': r.id,
  'name': r.name,
  'cardCode': '',
  'phone': r.phone,
  'parentName': r.guardianName,
  'parentPhone': r.parentPhone,
  'groupId': r.groupId,
  'discountType': 'none',
  'discountValue': '0.00',
  'discountIsPercent': true,
  'isPrivate': false,
  'status': 'active',
  'updatedAt': r.submittedAt,
});

final _uuidRe = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Reads the `pending_registrations` feed table and writes through the outbox
/// (`pending_registration.convert` / `.dismiss`).
class RegistrationsRepository implements RegistrationsAccess {
  RegistrationsRepository({
    required Database db,
    required Outbox outbox,
    Stream<void>? changes,
  }) : _db = db,
       _outbox = outbox,
       _external = changes;

  final Database _db;
  final Outbox _outbox;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  Future<List<PendingRegistrationRow>> _read() async {
    final spec = feedTableFor('pending_registrations')!;
    final rows = [
      for (final r in await _db.query('pending_registrations'))
        PendingRegistrationRow.fromJson({'id': r['id'], ...spec.decodeData(r)}),
    ];
    rows.sort((a, b) => b.submittedAt.compareTo(a.submittedAt));
    return rows;
  }

  @override
  Stream<List<PendingRegistrationRow>> watch() {
    late StreamController<List<PendingRegistrationRow>> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    Future<void> emit() async {
      try {
        final v = await _read();
        if (!out.isClosed) out.add(v);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<List<PendingRegistrationRow>>(
      onListen: () {
        own = _ticks.stream.listen((_) => emit());
        ext = _external?.listen((_) => emit());
        emit();
      },
      onCancel: () async {
        await own?.cancel();
        await ext?.cancel();
      },
    );
    return out.stream;
  }

  Future<void> _requireOnPhone(String id) async {
    if (!_uuidRe.hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'a lowercase uuid');
    }
    final rows = await _db.query(
      'pending_registrations',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty) throw const RegistrationGone();
  }

  @override
  Future<String> convert(String registrationId, StudentDraft draft) async {
    await _requireOnPhone(registrationId);
    // The same strict rules as student.create; the client picks the student id
    // (the server keeps it), so the pending row is already the final one.
    final student = StudentsRepository.createPayload(draft);
    await _outbox.enqueue('pending_registration.convert', {
      'id': registrationId,
      'student': student,
    });
    _ticks.add(null);
    return student['id']! as String;
  }

  @override
  Future<void> dismiss(String id) async {
    await _requireOnPhone(id);
    await _outbox.enqueue('pending_registration.dismiss', {'id': id});
    _ticks.add(null);
  }
}
