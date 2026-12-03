import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

const kMarkAttendance = 'mark_attendance';
const kViewAttendance = 'view_attendance';

/// Strict contracts in `apps/api/src/sessions/attendance.commands.ts`. The row id
/// is the natural key `sessionRowId(attendance, student, group, date)`, so a feed
/// row for the same mark always lands on the same id.
final Map<String, CommandSpec> attendanceSpecs = {
  'attendance.mark': const CommandSpec(
    type: 'attendance.mark',
    permission: kMarkAttendance,
    labelAr: 'تسجيل حضور',
    applyLocal: _applyMark,
  ),
  'attendance.clear': const CommandSpec(
    type: 'attendance.clear',
    permission: kMarkAttendance,
    labelAr: 'مسح تسجيل حضور',
    applyLocal: _applyClear,
  ),
};

/// The stored row of a natural key, by the key columns (not only the id), so a row
/// under another id is reused and the key is never doubled.
Future<Map<String, Object?>?> _byKey(
  Transaction tx,
  String studentId,
  String groupId,
  String date,
) async {
  final rows = await tx.query(
    'attendance',
    where: 'student_id = ? AND group_id = ? AND date = ?',
    whereArgs: [studentId, groupId, date],
    limit: 1,
  );
  return rows.isEmpty ? null : rows.first;
}

/// Upsert on (student, group, date). An authoritative row (`pending = 0`) is
/// updated in place and stays authoritative; a pending row follows the latest
/// command; a missing key inserts a pending row.
Future<void> _applyMark(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  final spec = feedTableFor('attendance')!;
  final studentId = p['studentId']! as String;
  final groupId = p['groupId']! as String;
  final date = p['date']! as String;
  final existing = await _byKey(tx, studentId, groupId, date);
  final id =
      (existing?['id'] as String?) ??
      sessionRowId(SessionKind.attendance, studentId, groupId, date);
  final old = existing == null ? null : spec.decodeData(existing);
  final data = <String, dynamic>{
    'id': id,
    'studentId': studentId,
    'groupId': groupId,
    'date': date,
    'status': p['status'],
    'notes': p['notes'],
    'markedBy': old?['markedBy'],
  };
  final pending = existing == null || existing[kPendingColumn] == 1;
  final row = spec.toRow(
    id,
    data,
    pending: pending,
    pendingCommandId: pending
        ? commandId
        : existing[kPendingCommandColumn] as String?,
  );
  if (existing == null) {
    await tx.insert(
      spec.table,
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  } else {
    await tx.update(spec.table, row, where: 'id = ?', whereArgs: [id]);
  }
}

/// Removes the row of the key (pending or authoritative); nothing there is a no-op.
Future<void> _applyClear(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  await tx.delete(
    'attendance',
    where: 'student_id = ? AND group_id = ? AND date = ?',
    whereArgs: [p['studentId'], p['groupId'], p['date']],
  );
}
