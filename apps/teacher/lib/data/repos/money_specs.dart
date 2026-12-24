import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

const kCollectPayments = 'collect_payments';
const kViewInvoices = 'view_invoices';
const kViewPayments = 'view_payments';
const kEditInvoices = 'edit_invoices';
const _manageSettings = 'manage_settings';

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
  // Derived money (collected, remaining, credit, conflicts) is the server's; these
  // have no local effect and the feed brings the result. Contracts:
  // `payment.commands.ts`, `credit.commands.ts`, `invoice.commands.ts`.
  'payment.reopen': const CommandSpec(
    type: 'payment.reopen',
    permission: kEditInvoices,
    labelAr: 'إلغاء مدفوع',
    applyLocal: _noLocalEffect,
  ),
  'credit.apply': const CommandSpec(
    type: 'credit.apply',
    permission: kEditInvoices,
    labelAr: 'دفع من المدفوع مقدم',
    applyLocal: _noLocalEffect,
  ),
  'credit.refund': const CommandSpec(
    type: 'credit.refund',
    permission: kEditInvoices,
    labelAr: 'رجوع فلوس للطالب',
    applyLocal: _noLocalEffect,
  ),
  'invoice.create': const CommandSpec(
    type: 'invoice.create',
    permission: kEditInvoices,
    labelAr: 'إنشاء فاتورة',
    applyLocal: _noLocalEffect,
  ),
  'invoice.cancel': const CommandSpec(
    type: 'invoice.cancel',
    permission: kEditInvoices,
    labelAr: 'إلغاء فاتورة',
    applyLocal: _noLocalEffect,
  ),
  'invoice.uncancel': const CommandSpec(
    type: 'invoice.uncancel',
    permission: kEditInvoices,
    labelAr: 'استرجاع فاتورة ملغاة',
    applyLocal: _noLocalEffect,
  ),
  'invoice.adjust': const CommandSpec(
    type: 'invoice.adjust',
    permission: kEditInvoices,
    labelAr: 'تعديل مبلغ فاتورة',
    applyLocal: _noLocalEffect,
  ),
  'invoice.add_extra': const CommandSpec(
    type: 'invoice.add_extra',
    permission: kEditInvoices,
    labelAr: 'إضافة مبلغ على فاتورة',
    applyLocal: _applyExtraAdd,
  ),
  'invoice.remove_extra': const CommandSpec(
    type: 'invoice.remove_extra',
    permission: kEditInvoices,
    labelAr: 'شيل مبلغ إضافي',
    applyLocal: _applyExtraRemove,
  ),
  'money_conflict.resolve': const CommandSpec(
    type: 'money_conflict.resolve',
    permission: kEditInvoices,
    labelAr: 'حل تعارض مالي',
    applyLocal: _applyConflictResolve,
  ),
  'invoice_adjustment.confirm': const CommandSpec(
    type: 'invoice_adjustment.confirm',
    permission: kEditInvoices,
    labelAr: 'تأكيد تعديل مقترح',
    applyLocal: _applyAdjustmentConfirm,
  ),
  'invoice_adjustment.dismiss': const CommandSpec(
    type: 'invoice_adjustment.dismiss',
    permission: kEditInvoices,
    labelAr: 'تجاهل تعديل مقترح',
    applyLocal: _applyAdjustmentDismiss,
  ),
  'billing_calendar.set': const CommandSpec(
    type: 'billing_calendar.set',
    permission: _manageSettings,
    labelAr: 'تعديل تقويم الشهر',
    applyLocal: _applyCalendarSet,
  ),
};

Future<void> _noLocalEffect(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {}

/// Rewrites the stored feed `data` of [entity] row [id] through [change], keeping
/// the pending marker as it is (an authoritative row stays authoritative; a
/// pending one follows [commandId]). A missing row is left missing. Idempotent.
Future<void> _rewrite(
  Transaction tx,
  String entity,
  String id,
  String commandId,
  Map<String, dynamic> Function(Map<String, dynamic> d) change,
) async {
  final spec = feedTableFor(entity)!;
  final rows = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (rows.isEmpty) return;
  final pending = rows.first[kPendingColumn] == 1;
  await tx.update(
    spec.table,
    {
      ...spec.toRow(id, change(spec.decodeData(rows.first)), pending: pending),
      kPendingCommandColumn: pending
          ? commandId
          : rows.first[kPendingCommandColumn],
    },
    where: 'id = ?',
    whereArgs: [id],
  );
}

/// The conflict leaves the open list at once; the server derives the rest.
Future<void> _applyConflictResolve(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => _rewrite(
  tx,
  'money_conflicts',
  p['id']! as String,
  commandId,
  (d) => {
    ...d,
    'status': 'resolved',
    'resolution': p['action'] == 'restore_payment'
        ? 'payment_restored'
        : 'acknowledged',
  },
);

Future<void> _applyAdjustmentConfirm(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => _rewrite(
  tx,
  'invoice_adjustments',
  p['id']! as String,
  commandId,
  (d) => {...d, 'status': 'confirmed'},
);

Future<void> _applyAdjustmentDismiss(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) => _rewrite(
  tx,
  'invoice_adjustments',
  p['id']! as String,
  commandId,
  (d) => {...d, 'status': 'dismissed'},
);

/// Marks an extra taken off here while the server's invoice still has its amount: [MoneyRepository] takes it out of what is
/// shown until the feed brings both rows.
const kRemovingKey = 'removing';

/// The row has the command's id on the server too, so the feed's takes its place. `INSERT OR IGNORE` as for a payment.
Future<void> _applyExtraAdd(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  final spec = feedTableFor('invoice_adjustments')!;
  final studentId = p['studentId']! as String, month = p['month']! as String;
  final at = await _clientTsOf(tx, commandId);
  await tx.insert(
    spec.table,
    spec.toRow(
      commandId,
      {
        'id': commandId,
        'invoiceId': invoiceId(studentId, month),
        'studentId': studentId,
        'month': month,
        'kind': 'manual',
        'delta': p['amount'],
        'proposedGross': null,
        'proposedDiscount': null,
        'reason': 'manual',
        'note': null,
        'title': p['title'],
        'status': 'confirmed',
        'createdBy': null,
        'decidedBy': null,
        'decidedAt': at,
        'createdAt': at,
      },
      pending: true,
      pendingCommandId: commandId,
    ),
    conflictAlgorithm: ConflictAlgorithm.ignore,
  );
}

Future<void> _applyExtraRemove(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  final id = p['id']! as String;
  final row = (await tx.query(
    'invoice_adjustments',
    columns: [kPendingColumn],
    where: 'id = ?',
    whereArgs: [id],
  )).firstOrNull;
  if (row == null) return;
  // One the server has not heard of yet was never in its total.
  final known = row[kPendingColumn] == 0;
  await _rewrite(
    tx,
    'invoice_adjustments',
    id,
    commandId,
    (d) => {...d, 'status': 'dismissed', if (known) kRemovingKey: true},
  );
}

/// 100 % has no row (a full month): the local row goes. Otherwise an existing row
/// is updated in place (its pending marker unchanged) and a missing one is
/// inserted pending, so the acked-command clearing removes it once the feed has
/// had its chance to deliver the real row. Idempotent.
Future<void> _applyCalendarSet(
  Transaction tx,
  Map<String, dynamic> p,
  String commandId,
) async {
  final spec = feedTableFor('billing_calendar')!;
  final month = p['month']! as String;
  final percent = p['percent']! as int;
  final id = calendarRowId(month);
  if (percent == 100) {
    await tx.delete(spec.table, where: 'id = ?', whereArgs: [id]);
    return;
  }
  final rows = await tx.query(spec.table, where: 'id = ?', whereArgs: [id]);
  if (rows.isEmpty) {
    await tx.insert(
      spec.table,
      spec.toRow(
        id,
        {'id': id, 'month': month, 'percent': percent},
        pending: true,
        pendingCommandId: commandId,
      ),
    );
    return;
  }
  await _rewrite(
    tx,
    'billing_calendar',
    id,
    commandId,
    (d) => {...d, 'percent': percent},
  );
}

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
    throw StateError('$commandId has no outbox client_ts');
  }
  return ts;
}
