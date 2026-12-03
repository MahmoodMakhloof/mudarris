import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../sync/command_specs.dart';
import 'session_support.dart';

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

Future<void> _applyMark(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => applySessionMark(tx, SessionKind.attendance, 'attendance', p, commandId);

/// Removes the row of the key (pending or authoritative); nothing there is a no-op.
Future<void> _applyClear(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => applySessionClear(tx, 'attendance', p);
