import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';
import 'exams_specs.dart';
import 'question_bank_specs.dart';
import 'students_specs.dart';

const _editGroups = 'edit_groups';

/// Command specs of the groups feature (strict contracts in
/// `apps/api/src/groups/group.commands.ts`).
final Map<String, CommandSpec> groupSpecs = {
  'group.create': const CommandSpec(
    type: 'group.create',
    permission: _editGroups,
    labelAr: 'إضافة مجموعة',
    applyLocal: _applyCreate,
  ),
  'group.patch': const CommandSpec(
    type: 'group.patch',
    permission: _editGroups,
    labelAr: 'تعديل مجموعة',
    applyLocal: _applyPatch,
  ),
  // The server checks the permission per entity (`edit_groups` for a group).
  'entity.delete': const CommandSpec(
    type: 'entity.delete',
    labelAr: 'حذف',
    applyLocal: _applyEntityDelete,
  ),
};

/// Feed `data` of a group from a `group.create` payload; the contract defaults
/// stand in for the fields the payload leaves out.
Map<String, dynamic> groupDataFromCreate(Map<String, dynamic> p) => {
  'id': p['id'],
  'name': p['name'],
  'subject': p['subject'],
  'stage': p['stage'],
  'gradeYear': p['gradeYear'],
  'schedule': p['schedule'] ?? const <Object>[],
  'maxStudents': p['maxStudents'],
  'billingMode': p['billingMode'] ?? 'monthly',
  'pricePerMonth': p['pricePerMonth'] ?? '0.00',
  'pricePerSession': p['pricePerSession'] ?? '0.00',
  'sessionsPerPayment': p['sessionsPerPayment'] ?? 1,
  'chargeAbsence': p['chargeAbsence'] ?? false,
  'isOnline': p['isOnline'] ?? false,
  'color': p['color'],
  'sortOrder': p['sortOrder'] ?? 0,
  'status': 'active',
};

/// Idempotent, and never touches an authoritative row: an existing `pending = 0`
/// row (the server's) wins; an existing pending row follows the latest command.
Future<void> _applyCreate(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final spec = feedTableFor('groups')!;
  final id = payload['id']! as String;
  final existing = await tx.query(
    spec.table,
    where: 'id = ?',
    whereArgs: [id],
  );
  if (existing.isNotEmpty && existing.first[kPendingColumn] != 1) return;
  await tx.insert(
    spec.table,
    spec.toRow(
      id,
      groupDataFromCreate(payload),
      pending: true,
      pendingCommandId: commandId,
    ),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

/// Merges the patched fields into the stored row. The pending marker of an
/// authoritative row stays 0 (the acked-projection clearing must never delete a
/// server row); a still-pending row follows the latest command.
Future<void> _applyPatch(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final fields = (payload['fields']! as Map).cast<String, dynamic>();
  await _rewrite(tx, payload['id']! as String, commandId, (d) {
    if (d['status'] == 'deleted') return null;
    return {...d, ...fields};
  });
}

/// `entity.delete` is registered once (above); each entity adds one handler here.
/// An entity without a handler is a no-op.
final Map<String, ApplyLocal> entityDeleteHandlers = {
  'group': _applyGroupDelete,
  'student': applyStudentDelete,
  'lesson': applyLessonDelete,
  'question': applyQuestionDelete,
  'exam': applyExamDelete,
};

Future<void> _applyEntityDelete(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final handler = entityDeleteHandlers[payload['entity']];
  if (handler == null) return;
  await handler(tx, payload, commandId);
}

Future<void> _applyGroupDelete(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => _rewrite(
  tx,
  payload['id']! as String,
  commandId,
  (d) => {...d, 'status': 'deleted'},
);

/// Rewrites a stored group through [change] (null = leave it), keeping the index
/// columns in step with the data.
Future<void> _rewrite(
  Transaction tx,
  String id,
  String commandId,
  Map<String, dynamic>? Function(Map<String, dynamic> data) change,
) async {
  final spec = feedTableFor('groups')!;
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
