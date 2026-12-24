import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

/// Expenses are for whoever sees the money reports: they are half of what is left at the end of the month.
const kExpenses = 'view_reports';

/// Strict contracts in `apps/api/src/money/expense.commands.ts`.
final Map<String, CommandSpec> expenseSpecs = {
  'expense.save': const CommandSpec(
    type: 'expense.save',
    permission: kExpenses,
    labelAr: 'تسجيل مصروف',
    applyLocal: _applySave,
  ),
  'expense.delete': const CommandSpec(
    type: 'expense.delete',
    permission: kExpenses,
    labelAr: 'مسح مصروف',
    applyLocal: _applyDelete,
  ),
};

/// A row the server has already confirmed stays confirmed.
Future<void> _applySave(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  final spec = feedTableFor('expenses')!;
  final id = p['id']! as String;
  final old = (await tx.query(
    spec.table,
    where: 'id = ?',
    whereArgs: [id],
  )).firstOrNull;
  final pending = old == null || old[kPendingColumn] == 1;
  await tx.insert(
    spec.table,
    spec.toRow(
      id,
      {
        'createdBy': old == null ? null : spec.decodeData(old)['createdBy'],
        'note': null,
        ...p,
      },
      pending: pending,
      pendingCommandId: pending
          ? commandId
          : old[kPendingCommandColumn] as String?,
    ),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _applyDelete(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => tx.delete('expenses', where: 'id = ?', whereArgs: [p['id']]);
