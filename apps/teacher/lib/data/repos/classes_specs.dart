import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

/// Writing what a class was about goes with marking its homework.
const kLogClass = 'mark_homework';

/// Cancelling, moving or adding a class goes with the group's timetable.
const kPlanClass = 'edit_groups';

/// Strict contracts in `apps/api/src/sessions/class.commands.ts`. Both write the one row of a group and a day, whose id is
/// the natural key `classDayId(group, date)`.
final Map<String, CommandSpec> classSpecs = {
  'class.log': const CommandSpec(
    type: 'class.log',
    permission: kLogClass,
    labelAr: 'كتابة شرح الحصة وواجبها',
    applyLocal: _applyLog,
  ),
  'class.plan': const CommandSpec(
    type: 'class.plan',
    permission: kPlanClass,
    labelAr: 'تغيير ميعاد حصة',
    applyLocal: _applyPlan,
  ),
};

/// Only what was sent changes: an absent field stays as it was.
Future<void> _applyLog(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => _write(tx, p, commandId, {
  for (final k in const ['topic', 'homework'])
    if (p.containsKey(k)) k: p[k],
});

/// The plan is one thing: what was not sent is not part of it.
Future<void> _applyPlan(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => _write(tx, p, commandId, {
  for (final k in const [
    'plan',
    'newDate',
    'newTime',
    'durationMinutes',
    'note',
  ])
    k: p[k],
});

/// A row the server has already confirmed stays confirmed; one that says nothing any more goes, as on the server.
Future<void> _write(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
  Map<String, dynamic> change,
) async {
  final spec = feedTableFor('class_days')!;
  final groupId = p['groupId']! as String, date = p['date']! as String;
  final id = classDayId(groupId, date);
  final old = (await tx.query(
    spec.table,
    where: 'id = ?',
    whereArgs: [id],
  )).firstOrNull;
  final data = <String, dynamic>{
    'topic': null,
    'homework': null,
    'plan': null,
    'newDate': null,
    'newTime': null,
    'durationMinutes': null,
    'note': null,
    'updatedBy': null,
    if (old != null) ...spec.decodeData(old),
    ...change,
    'id': id,
    'groupId': groupId,
    'date': date,
  };
  if (data['topic'] == null &&
      data['homework'] == null &&
      data['plan'] == null) {
    await tx.delete(spec.table, where: 'id = ?', whereArgs: [id]);
    return;
  }
  final pending = old == null || old[kPendingColumn] == 1;
  await tx.insert(
    spec.table,
    spec.toRow(
      id,
      data,
      pending: pending,
      pendingCommandId: pending
          ? commandId
          : old[kPendingCommandColumn] as String?,
    ),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}
