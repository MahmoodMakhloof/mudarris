import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

const _editStudents = 'edit_students';

/// Command specs of the students feature (strict contracts in
/// `apps/api/src/students/student.commands.ts`). `entity.delete` for a student
/// is the [applyStudentDelete] handler registered in `entityDeleteHandlers`.
final Map<String, CommandSpec> studentSpecs = {
  'student.create': const CommandSpec(
    type: 'student.create',
    permission: _editStudents,
    labelAr: 'إضافة طالب',
    applyLocal: applyStudentCreate,
  ),
  'student.patch': const CommandSpec(
    type: 'student.patch',
    permission: _editStudents,
    labelAr: 'تعديل بيانات طالب',
    applyLocal: _applyPatch,
  ),
  // The server takes it from the owner only.
  'student.erase': const CommandSpec(
    type: 'student.erase',
    labelAr: 'مسح بيانات طالب نهائيًا',
    applyLocal: applyStudentErase,
  ),
};

/// Feed `data` of a student from a `student.create` payload; the contract
/// defaults stand in for the fields the payload leaves out.
Map<String, dynamic> studentDataFromCreate(Map<String, dynamic> p) {
  final now = DateTime.now().toUtc();
  return {
    'id': p['id'],
    'name': p['name'],
    'cardCode': p['cardCode'],
    'phone': p['phone'],
    'parentName': p['parentName'],
    'parentPhone': p['parentPhone'],
    'groupId': p['groupId'],
    'discountType': p['discountType'] ?? 'none',
    'discountValue': p['discountValue'] ?? '0.00',
    'discountIsPercent': p['discountIsPercent'] ?? true,
    'exemptionReason': p['exemptionReason'],
    'familyId': p['familyId'],
    'isPrivate': p['isPrivate'] ?? false,
    'customMonthlyFee': p['customMonthlyFee'],
    'privateSchedule': p['privateSchedule'],
    'status': p['status'] ?? 'active',
    'notes': p['notes'],
    'joinDate': p['joinDate'] ?? now.toIso8601String().substring(0, 10),
    'deletedAt': null,
    'updatedAt': now.toIso8601String(),
  };
}

/// Idempotent, and never touches an authoritative row: an existing `pending = 0`
/// row (the server's) wins; an existing pending row follows the latest command.
Future<void> applyStudentCreate(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final spec = feedTableFor('students')!;
  final id = payload['id']! as String;
  final existing = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (existing.isNotEmpty && existing.first[kPendingColumn] != 1) return;
  await tx.insert(
    spec.table,
    spec.toRow(
      id,
      studentDataFromCreate(payload),
      pending: true,
      pendingCommandId: commandId,
    ),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _applyPatch(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final fields = (payload['fields']! as Map).cast<String, dynamic>();
  await _rewrite(tx, payload['id']! as String, commandId, (d) {
    if (d['deletedAt'] != null) return null;
    return {...d, ...fields};
  });
}

/// `entity.delete {entity: 'student'}`: a soft delete (`deletedAt` set), like the
/// server's. Already deleted stays as it is.
Future<void> applyStudentDelete(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => _rewrite(
  tx,
  payload['id']! as String,
  commandId,
  (d) => d['deletedAt'] != null
      ? null
      : {...d, 'deletedAt': DateTime.now().toUtc().toIso8601String()},
);

/// `student.erase`: this phone forgets him at once, before the server is told. What he did (attendance, homework, results)
/// goes when the change feed says so.
Future<void> applyStudentErase(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => _rewrite(
  tx,
  payload['id']! as String,
  commandId,
  (d) => {
    ...d,
    for (final k in [
      'phone',
      'parentName',
      'parentPhone',
      'groupId',
      'familyId',
      'exemptionReason',
      'privateSchedule',
      'notes',
      'joinDate',
    ])
      k: null,
    'name': 'طالب اتمسحت بياناته',
    'status': 'inactive',
    'deletedAt': d['deletedAt'] ?? DateTime.now().toUtc().toIso8601String(),
  },
);

/// Rewrites a stored student through [change] (null = leave it), keeping the
/// index columns in step. An authoritative row's pending marker stays 0 (acked
/// clearing must never drop a server row); a pending row follows [commandId].
Future<void> _rewrite(
  Transaction tx,
  String id,
  String commandId,
  Map<String, dynamic>? Function(Map<String, dynamic> data) change,
) async {
  final spec = feedTableFor('students')!;
  final rows = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (rows.isEmpty) return;
  final next = change(spec.decodeData(rows.first));
  if (next == null) return;
  final pending = rows.first[kPendingColumn] == 1;
  await tx.update(
    spec.table,
    {
      ...spec.toRow(id, next, pending: pending),
      kPendingCommandColumn: pending
          ? commandId
          : rows.first[kPendingCommandColumn],
    },
    where: 'id = ?',
    whereArgs: [id],
  );
}
