import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

const kCollectPayments = 'collect_payments';
const kViewInvoices = 'view_invoices';

/// Strict contract in `apps/api/src/money/payment.commands.ts`. The projection is a
/// `pending = 1` `payment_events` row whose id is the commandId (the server's event
/// id), so the feed row for the same payment lands on the same id.
final Map<String, CommandSpec> moneySpecs = {
  'payment.record': const CommandSpec(
    type: 'payment.record',
    permission: kCollectPayments,
    labelAr: 'تحصيل دفعة',
    applyLocal: _applyPaymentRecord,
  ),
};

/// `INSERT OR IGNORE` (ruling P3-8 a): a re-projection, or a feed row that already
/// arrived under this id, is never overwritten. Idempotent.
Future<void> _applyPaymentRecord(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  final spec = feedTableFor('payment_events')!;
  final studentId = p['studentId']! as String;
  final month = p['month']! as String;
  final ts = await _clientTsOf(tx, commandId);
  await tx.insert(
    spec.table,
    spec.toRow(
      commandId,
      {
        'id': commandId,
        'studentId': studentId,
        'invoiceId': invoiceId(studentId, month),
        'month': month,
        'kind': 'payment',
        'amount': p['amount'],
        'method': p['method'] ?? 'cash',
        'note': p['note'],
        'seenCollected': null,
        'seenEventIds': null,
        'restoresEventId': null,
        'clientTs': ts,
        'effectiveTs': ts,
        'receivedAt': ts,
        'actorId': '',
      },
      pending: true,
      pendingCommandId: commandId,
    ),
    conflictAlgorithm: ConflictAlgorithm.ignore,
  );
}

/// The `client_ts` the outbox stored for [commandId] (the row is written before
/// `applyLocal` runs, in the same transaction).
Future<String> _clientTsOf(Transaction tx, String commandId) async {
  final rows = await tx.query(
    LocalTables.outbox,
    columns: ['client_ts'],
    where: 'command_id = ?',
    whereArgs: [commandId],
    limit: 1,
  );
  final ts = rows.isEmpty ? null : rows.first['client_ts'] as String?;
  if (ts == null || ts.isEmpty) {
    // Never a wall-clock fallback: effective_ts must be identical on every
    // re-projection. The outbox row is always written first, in this transaction.
    throw StateError('payment.record $commandId has no outbox client_ts');
  }
  return ts;
}
