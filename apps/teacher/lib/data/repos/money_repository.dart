import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../db/tables.dart';
import '../sync/outbox.dart';
import 'profile_repository.dart';

export 'money_specs.dart' show kCollectPayments, kViewInvoices, moneySpecs;

/// The largest amount one `payment.record` may carry (server: `1000000.00`).
const kMaxPayment = Money(100000000);

/// A collect request the strict server schema would refuse. Thrown before anything
/// is enqueued; [message] is Arabic and safe to show.
class CollectInputError implements Exception {
  const CollectInputError(this.field, this.message);

  /// `amount`, `month`, `method`, `note` or `studentId`.
  final String field;
  final String message;

  @override
  String toString() => 'CollectInputError($field: $message)';
}

const kAmountInvalidMessage = 'اكتب مبلغًا صحيحًا (جنيه، رقمين عشريين بحد أقصى)';
const kAmountZeroMessage = 'المبلغ لازم يكون أكبر من صفر';
const kAmountTooBigMessage = 'المبلغ أكبر من الحد المسموح (1,000,000)';

/// Reads a typed amount. Arabic-Indic digits and the Arabic decimal separator are
/// normalised; `,` is accepted only as proper thousands grouping (`1,250.50`), never
/// as a decimal comma (`250,50` would otherwise become 25050). Returns the exact
/// [Money] or throws [CollectInputError] (empty, zero, negative, junk, more than two
/// decimals, above `1000000.00`).
Money parseAmountInput(String typed) {
  final t = normalizeDigits(typed).trim();
  final m = RegExp(
    r'^(\d{1,3}(?:,\d{3})+|\d{1,10})(?:\.(\d{1,2}))?$',
  ).firstMatch(t);
  if (m == null) throw const CollectInputError('amount', kAmountInvalidMessage);
  final whole = int.parse(m.group(1)!.replaceAll(',', ''));
  final frac = int.parse((m.group(2) ?? '').padRight(2, '0'));
  final v = Money(whole * 100 + frac);
  if (v.piastres <= 0) {
    throw const CollectInputError('amount', kAmountZeroMessage);
  }
  if (v.piastres > kMaxPayment.piastres) {
    throw const CollectInputError('amount', kAmountTooBigMessage);
  }
  return v;
}

/// One invoice as the screens show it: the server row plus the device's own
/// unconfirmed payments.
class InvoiceView {
  const InvoiceView({
    required this.row,
    required this.pendingCollected,
    required this.displayCollected,
    required this.displayRemaining,
    required this.overdue,
    this.isPlaceholder = false,
    this.pendingCount = 0,
  });

  /// A pending payment for a month the feed has no invoice for yet (the server
  /// creates it when the payment arrives). All money zero except the pending sum.
  factory InvoiceView.placeholder(
    String studentId,
    String month, {
    Money pendingCollected = Money.zero,
    int pendingCount = 0,
  }) {
    final sid = studentId.toLowerCase();
    final p = month.split('-').map(int.parse).toList();
    final last = DateTime.utc(p[0], p[1] + 1, 0);
    final row = InvoiceRow.fromJson({
      'id': invoiceId(sid, month),
      'studentId': sid,
      'month': month,
      'groupId': null,
      'mode': 'monthly',
      'sessionCount': null,
      'pricing': null,
      'gross': '0.00',
      'discount': '0.00',
      'adjustmentsTotal': '0.00',
      'net': '0.00',
      'collected': '0.00',
      'overpaid': '0.00',
      'remaining': '0.00',
      'status': 'pending',
      'lastReopenTs': null,
      'issuedOn': '$month-01',
      'dueOn': ymd(last),
      'origin': 'payment',
      'cancelledAt': null,
      'cancelReason': null,
      'updatedAt': '',
    });
    return InvoiceView(
      row: row,
      pendingCollected: pendingCollected,
      displayCollected: pendingCollected,
      displayRemaining: Money.zero,
      overdue: false,
      isPlaceholder: true,
      pendingCount: pendingCount,
    );
  }

  final InvoiceRow row;

  /// Sum of this device's `pending = 1` payments for the invoice.
  final Money pendingCollected;

  /// `row.collected + pendingCollected`.
  final Money displayCollected;

  /// `max(0, row.net - displayCollected)`.
  final Money displayRemaining;

  /// `pending`/`partial` and tenant today is past `dueOn + graceDays`.
  final bool overdue;

  /// No invoice row has arrived yet; the row is synthetic.
  final bool isPlaceholder;

  /// How many unconfirmed payments make up [pendingCollected].
  final int pendingCount;

  bool get hasPending => pendingCount > 0;
}

/// What the money screens need; widget tests fake it.
abstract interface class MoneyAccess {
  /// Today (`YYYY-MM-DD`) in the tenant's timezone, read again on every call.
  Future<String> today();

  Future<List<InvoiceView>> invoices({
    String? month,
    String? studentId,
    Set<InvoiceStatus>? statuses,
  });

  Stream<List<InvoiceView>> watchInvoices({
    String? month,
    String? studentId,
    Set<InvoiceStatus>? statuses,
  });

  /// Validates like the strict server schema and enqueues `payment.record`.
  /// [amount] is what the teacher typed. Never blocked by the tenant's status.
  Future<void> collect({
    required String studentId,
    required String month,
    required String amount,
    PaymentMethod method = PaymentMethod.cash,
    String? note,
  });
}

/// Invoices and payment collection: reads the `invoices` and `payment_events` feed
/// tables, writes through the outbox (`payment.record`). Invoice generation and
/// money derivation are the server's; this never recomputes `collected`.
class MoneyRepository implements MoneyAccess {
  MoneyRepository({
    required Database db,
    required Outbox outbox,
    ProfileAccess? profile,
    DateTime Function()? now,
    Stream<void>? changes,
  }) : _db = db,
       _outbox = outbox,
       _profile = profile,
       _now = now ?? DateTime.now,
       _external = changes;

  final Database _db;
  final Outbox _outbox;
  final ProfileAccess? _profile;
  final DateTime Function() _now;
  final Stream<void>? _external;
  final _ticks = StreamController<void>.broadcast(sync: true);

  static const _methods = {
    PaymentMethod.cash,
    PaymentMethod.instapay,
    PaymentMethod.wallet,
    PaymentMethod.other,
  };

  Future<({String today, int grace})> _tenant() async {
    var zone = EgyptDefaults.timezone;
    var grace = 0;
    try {
      final row = await _profile?.watch().first;
      if (row != null) {
        zone = row.timezone;
        grace = row.billing.graceDays;
      }
    } on Object {
      // No profile yet: the Egyptian default zone and no grace, never the device's.
    }
    return (today: tenantToday(zone, now: _now()), grace: grace);
  }

  @override
  Future<String> today() async => (await _tenant()).today;

  @override
  Future<List<InvoiceView>> invoices({
    String? month,
    String? studentId,
    Set<InvoiceStatus>? statuses,
  }) async {
    final tenant = await _tenant();
    final spec = feedTableFor('invoices')!;
    final where = <String>[];
    final args = <Object?>[];
    if (month != null) {
      where.add('month = ?');
      args.add(month);
    }
    if (studentId != null) {
      where.add('student_id = ?');
      args.add(studentId.toLowerCase());
    }
    if (statuses != null) {
      if (statuses.isEmpty) return const [];
      where.add('status IN (${List.filled(statuses.length, '?').join(',')})');
      args.addAll(statuses.map((s) => s.wire));
    }
    final rows = await _db.query(
      spec.table,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args,
      orderBy: 'month DESC, id',
    );
    final pending = await _pendingByInvoice();
    final out = <InvoiceView>[];
    for (final r in rows) {
      final row = InvoiceRow.fromJson({'id': r['id'], ...spec.decodeData(r)});
      final p = pending[row.id];
      out.add(_view(row, p, tenant));
    }
    // A payment whose month has no invoice row at all yet shows as a placeholder
    // (not when the row exists but a filter hides it).
    final orphans = [
      for (final e in pending.entries)
        if (!await _invoiceExists(e.key)) e.value,
    ];
    final wantPending =
        statuses == null || statuses.contains(InvoiceStatus.pending);
    if (wantPending) {
      for (final o in orphans) {
        if (month != null && o.month != month) continue;
        if (studentId != null && o.studentId != studentId.toLowerCase()) {
          continue;
        }
        out.add(
          InvoiceView.placeholder(
            o.studentId,
            o.month,
            pendingCollected: o.sum,
            pendingCount: o.count,
          ),
        );
      }
      out.sort((a, b) {
        final c = b.row.month.compareTo(a.row.month);
        return c != 0 ? c : a.row.id.compareTo(b.row.id);
      });
    }
    return out;
  }

  InvoiceView _view(
    InvoiceRow row,
    _Pending? p,
    ({String today, int grace}) tenant,
  ) {
    final pendingSum = p?.sum ?? Money.zero;
    final collected = row.collected + pendingSum;
    final left = row.net - collected;
    final open =
        row.status == InvoiceStatus.pending ||
        row.status == InvoiceStatus.partial;
    return InvoiceView(
      row: row,
      pendingCollected: pendingSum,
      displayCollected: collected,
      displayRemaining: left.isNegative ? Money.zero : left,
      // A fully covered invoice (pending payments included) is not overdue.
      overdue:
          open &&
          left.piastres > 0 &&
          tenant.today.compareTo(addDays(row.dueOn, tenant.grace)) > 0,
      pendingCount: p?.count ?? 0,
    );
  }

  Future<bool> _invoiceExists(String id) async => (await _db.query(
    'invoices',
    columns: ['id'],
    where: 'id = ?',
    whereArgs: [id],
    limit: 1,
  )).isNotEmpty;

  /// The unconfirmed payments, grouped by invoice. Only `pending = 1` rows count
  /// (ruling P3-8 c): the feed row of a confirmed payment is already inside the
  /// server's `collected`.
  Future<Map<String, _Pending>> _pendingByInvoice() async {
    final spec = feedTableFor('payment_events')!;
    final rows = await _db.query(
      spec.table,
      where: '$kPendingColumn = 1 AND kind = ?',
      whereArgs: ['payment'],
    );
    final out = <String, _Pending>{};
    for (final r in rows) {
      final d = spec.decodeData(r);
      final amount = Money.parse(d['amount']! as String);
      final studentId = d['studentId']! as String;
      final month = d['month']! as String;
      final id = (r['invoice_id'] as String?) ?? invoiceId(studentId, month);
      final cur = out[id] ?? _Pending(studentId, month);
      cur.sum = cur.sum + amount;
      cur.count++;
      out[id] = cur;
    }
    return out;
  }

  @override
  Stream<List<InvoiceView>> watchInvoices({
    String? month,
    String? studentId,
    Set<InvoiceStatus>? statuses,
  }) {
    late StreamController<List<InvoiceView>> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    Future<void> emit() async {
      try {
        final v = await invoices(
          month: month,
          studentId: studentId,
          statuses: statuses,
        );
        if (!out.isClosed) out.add(v);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<List<InvoiceView>>(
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

  @override
  Future<void> collect({
    required String studentId,
    required String month,
    required String amount,
    PaymentMethod method = PaymentMethod.cash,
    String? note,
  }) async {
    final sid = studentId.toLowerCase();
    if (!RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    ).hasMatch(sid)) {
      throw const CollectInputError('studentId', 'الطالب غير معروف');
    }
    final money = parseAmountInput(amount);
    await _checkMonth(month);
    if (!_methods.contains(method)) {
      throw const CollectInputError('method', 'طريقة الدفع غير مدعومة');
    }
    final n = note?.trim() ?? '';
    if (n.length > 500) {
      throw const CollectInputError('note', 'الملاحظة أطول من 500 حرف');
    }
    // No tenant-status check: the server never refuses money, so neither does
    // the client (SYNC_PROTOCOL "Never refuse money").
    await _outbox.enqueue('payment.record', {
      'studentId': sid,
      'month': month,
      'amount': money.toWire(),
      'method': method.wire,
      if (n.isNotEmpty) 'note': n,
    });
    _ticks.add(null);
  }

  /// `YYYY-MM`, `2020-01` up to the tenant's current month + 2.
  Future<void> _checkMonth(String month) async {
    final m = RegExp(r'^(\d{4})-(0[1-9]|1[0-2])$').firstMatch(month);
    const bad = CollectInputError('month', 'الشهر غير صحيح');
    if (m == null) throw bad;
    int idx(int y, int mo) => y * 12 + (mo - 1);
    final value = idx(int.parse(m.group(1)!), int.parse(m.group(2)!));
    final today = (await _tenant()).today.split('-').map(int.parse).toList();
    final max = idx(today[0], today[1]) + 2;
    if (value < idx(2020, 1) || value > max) throw bad;
  }
}

class _Pending {
  _Pending(this.studentId, this.month);

  final String studentId;
  final String month;
  Money sum = Money.zero;
  int count = 0;
}
