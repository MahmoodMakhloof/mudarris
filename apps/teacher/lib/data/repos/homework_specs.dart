import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../sync/command_specs.dart';
import 'session_support.dart';

const kMarkHomework = 'mark_homework';
const kViewHomework = 'view_homework';

/// Strict contracts in `apps/api/src/sessions/homework.commands.ts`. The row id is
/// the natural key `sessionRowId(homework, student, group, date)`, so a feed row
/// for the same mark always lands on the same id (and never on an attendance id).
final Map<String, CommandSpec> homeworkSpecs = {
  'homework.mark': const CommandSpec(
    type: 'homework.mark',
    permission: kMarkHomework,
    labelAr: 'تسجيل واجب',
    applyLocal: _applyMark,
  ),
  'homework.clear': const CommandSpec(
    type: 'homework.clear',
    permission: kMarkHomework,
    labelAr: 'مسح تسجيل واجب',
    applyLocal: _applyClear,
  ),
};

Future<void> _applyMark(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => applySessionMark(tx, SessionKind.homework, 'homework', p, commandId);

Future<void> _applyClear(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => applySessionClear(tx, 'homework', p);
