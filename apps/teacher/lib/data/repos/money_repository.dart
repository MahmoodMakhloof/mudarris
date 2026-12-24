import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../db/tables.dart';
import '../sync/outbox.dart';
import 'money_specs.dart' show kRemovingKey;
import 'profile_repository.dart';

export 'money_specs.dart'
    show
        kCollectPayments,
        kEditInvoices,
        kViewInvoices,
        kViewPayments,
        moneySpecs;

/// The largest amount one `payment.record` may carry (server: `1000000.00`).
const kMaxPayment = Money(100000000);

/// The most seen events one `payment.reopen` may carry (server `MAX_SEEN_EVENT_IDS`).
const kMaxSeenEventIds = 200;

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

/// A credit command for the student is still waiting to be sent: a second one
/// would race the balance (a double refund).
const kCreditAlreadyQueuedMessage =
    'فيه طلب على المدفوع مقدم لنفس الطالب لسه متبعتش. استنى لما يتبعت وجرّب تاني';

const kAmountInvalidMessage =
    'اكتب مبلغ صحيح بالجنيه، ورقمين بعد العلامة على الأكتر';
const kAmountZeroMessage = 'المبلغ لازم يكون أكبر من صفر';
const kAmountTooBigMessage = 'المبلغ أكبر من الحد المسموح (1,000,000)';

/// Reads a typed amount. Arabic-Indic digits and the Arabic decimal separator are
/// normalised; `,` is accepted only as proper thousands grouping (`1,250.50`), never
/// as a decimal comma (`250,50` would otherwise become 25050). Returns the exact
/// [Money] or throws [CollectInputError] (empty, zero, negative, junk, more than two
/// decimals, above `1000000.00`).
Money parseAmountInput(String typed) => _parseUnsigned(typed);

Money _parseUnsigned(
  String typed, {
  String field = 'amount',
  bool allowZero = false,
}) {
  final t = normalizeDigits(typed).trim();
  final m = RegExp(
    r'^(\d{1,3}(?:,\d{3})+|\d{1,10})(?:\.(\d{1,2}))?$',
  ).firstMatch(t);
  if (m == null) throw CollectInputError(field, kAmountInvalidMessage);
  final whole = int.parse(m.group(1)!.replaceAll(',', ''));
  final frac = int.parse((m.group(2) ?? '').padRight(2, '0'));
  final v = Money(whole * 100 + frac);
  if (v.piastres <= 0 && !allowZero) {
    throw CollectInputError(field, kAmountZeroMessage);
  }
  if (v.piastres > kMaxPayment.piastres) {
    throw CollectInputError(field, kAmountTooBigMessage);
  }
  return v;
}

/// A fee or discount typed in the student form: the same rules as an amount
/// ([parseAmountInput]) except that zero is allowed.
Money parseFeeInput(String typed, {String field = 'fee'}) =>
    _parseUnsigned(typed, field: field, allowZero: true);

const kDeltaInvalidMessage = 'اكتب مبلغ صحيح: بالسالب للخصم أو بالموجب للزيادة';

/// A signed adjustment (`invoice.adjust` delta): an optional `+` or `-` (also the
/// Arabic minus signs), then the same amount rules as [parseAmountInput]. Zero and
/// more than `1000000.00` either way are refused.
Money parseDeltaInput(String typed) {
  var t = normalizeDigits(typed).trim();
  var negative = false;
  if (t.isNotEmpty && '+-\u2212\u2013\u2012'.contains(t[0])) {
    negative = t[0] != '+';
    t = t.substring(1).trim();
  }
  final Money m;
  try {
    m = _parseUnsigned(t, field: 'delta');
  } on CollectInputError catch (e) {
    throw CollectInputError(
      'delta',
      e.message == kAmountInvalidMessage ? kDeltaInvalidMessage : e.message,
    );
  }
  return negative ? Money(-m.piastres) : m;
}

/// An amount with a name on a month's invoice: a booklet, a book. The family reads it too.
class InvoiceExtra {
  const InvoiceExtra({
    required this.id,
    required this.title,
    required this.amount,
    this.pending = false,
  });

  final String id;
  final String title;
  final Money amount;

  /// Not on the server yet.
  final bool pending;
}

/// The longest title of an extra.
const kMaxExtraTitle = 60;

/// One invoice as the screens show it: the server row plus the device's own
/// unconfirmed payments and extras.
class InvoiceView {
  const InvoiceView({
    required this.row,
    required this.pendingCollected,
    required this.displayCollected,
    required this.displayRemaining,
    required this.overdue,
    this.isPlaceholder = false,
    this.pendingCount = 0,
    this.extras = const [],
    Money? displayNet,
  }) : _net = displayNet;

  /// A pending payment or extra for a month the feed has no invoice for yet (the server
  /// creates it when either arrives). All money zero except what is pending.
  factory InvoiceView.placeholder(
    String studentId,
    String month, {
    Money pendingCollected = Money.zero,
    int pendingCount = 0,
    List<InvoiceExtra> extras = const [],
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
    final net = extras.fold(Money.zero, (s, x) => s + x.amount);
    final left = net - pendingCollected;
    return InvoiceView(
      row: row,
      pendingCollected: pendingCollected,
      displayCollected: pendingCollected,
      displayRemaining: left.isNegative ? Money.zero : left,
      overdue: false,
      isPlaceholder: true,
      pendingCount: pendingCount,
      extras: extras,
      displayNet: net,
    );
  }

  final InvoiceRow row;

  /// Sum of this device's `pending = 1` payments for the invoice.
  final Money pendingCollected;

  /// `row.collected + pendingCollected`.
  final Money displayCollected;

  final Money? _net;

  /// `row.net` with this device's own extras added, and the ones it took off taken out.
  Money get displayNet => _net ?? row.net;

  /// The extras that stand, oldest first.
  final List<InvoiceExtra> extras;

  /// `max(0, displayNet - displayCollected)`.
  final Money displayRemaining;

  /// `pending`/`partial` and tenant today is past `dueOn + graceDays`.
  final bool overdue;

  /// No invoice row has arrived yet; the row is synthetic.
  final bool isPlaceholder;

  /// How many unconfirmed payments make up [pendingCollected].
  final int pendingCount;

  bool get hasPending => pendingCount > 0;

  /// The server's status, unless an extra of this device put something back on a paid invoice.
  InvoiceStatus get displayStatus =>
      row.status != InvoiceStatus.paid || displayRemaining.piastres <= 0
      ? row.status
      : displayCollected.piastres > 0
      ? InvoiceStatus.partial
      : InvoiceStatus.pending;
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

  /// The events the device displays for [invoiceId] (see [ReopenSeen]). Throws
  /// [ReopenUnavailable] when the list cannot be built.
  Future<ReopenSeen> reopenSeen(String invoiceId);

  /// Enqueues `payment.reopen` with the seen events built at this moment.
  Future<void> reopen(String invoiceId, {String? reason});

  Stream<List<MoneyConflictRow>> watchConflicts();
  Future<void> resolveConflict(String id, ConflictAction action);

  Stream<List<InvoiceAdjustmentRow>> watchAdjustments();
  Future<void> confirmAdjustment(String id);
  Future<void> dismissAdjustment(String id);

  /// Credit balance per student id (students with no row are absent).
  Stream<Map<String, Money>> watchCredits();
  Future<void> applyCredit({
    required String studentId,
    required String month,
    required String amount,
  });
  Future<void> refundCredit({
    required String studentId,
    required String amount,
    String? note,
  });

  Future<void> createInvoice({
    required String studentId,
    required String month,
  });
  Future<void> cancelInvoice({
    required String studentId,
    required String month,
    String? reason,
  });
  Future<void> uncancelInvoice({
    required String studentId,
    required String month,
  });
  Future<void> adjustInvoice({
    required String studentId,
    required String month,
    required String delta,
    required String reason,
  });

  /// Puts an amount under a name (a booklet, a book) on a month of each student; the family reads the name. An invoice is
  /// made where there is none. Returns the ids of what was added, for [removeExtra].
  Future<List<String>> addExtra({
    required List<String> studentIds,
    required String month,
    required String title,
    required String amount,
  });

  /// Takes an extra off again; what was paid for it becomes credit.
  Future<void> removeExtra(String id);

  /// Month to percent (a full month has no entry).
  Stream<Map<String, int>> watchCalendar();
  Future<void> setCalendar(String month, int percent);

  /// Online `GET /reports/money`. Throws [MoneyReportException].
  Future<MoneyReport> monthReport(String month);
}

/// What `payment.reopen` carries about what the device displayed.
class ReopenSeen {
  const ReopenSeen({required this.eventIds, required this.collected});

  /// Every displayed counted `payment`/`credit` event, the device's own unsent
  /// payments (by commandId) included.
  final List<String> eventIds;

  /// The `collected` the device displays (`displayCollected`).
  final Money collected;
}

/// The seen-event list cannot be built, so a reopen is refused (it would flag
/// every voided event as a conflict). [message] is Arabic.
class ReopenUnavailable implements Exception {
  const ReopenUnavailable(this.message);
  final String message;
  @override
  String toString() => 'ReopenUnavailable($message)';
}

enum ConflictAction {
  acknowledge('acknowledge'),
  restorePayment('restore_payment');

  const ConflictAction(this.wire);
  final String wire;
}

/// The online month report could not be read. [offline] is true when the phone
/// has no connection; [message] is Arabic and safe to show.
class MoneyReportException implements Exception {
  const MoneyReportException(this.message, {this.offline = false});
  final String message;
  final bool offline;
  @override
  String toString() => 'MoneyReportException($message)';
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
    ReportsApi? reports,
  }) : _reports = reports,
       _db = db,
       _outbox = outbox,
       _profile = profile,
       _now = now ?? DateTime.now,
       _external = changes;

  final ReportsApi? _reports;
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
    // A payment or an extra whose month has no invoice row at all yet shows as a placeholder
    // (not when the row exists but a filter hides it).
    final orphans = [
      for (final e in pending.entries)
        if (e.value.isPending && !await _invoiceExists(e.key)) e.value,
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
            extras: o.extras,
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
    final net = row.net + (p?.onNet ?? Money.zero);
    final left = net - collected;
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
      extras: p?.extras ?? const [],
      displayNet: net,
    );
  }

  Future<bool> _invoiceExists(String id) async => (await _db.query(
    'invoices',
    columns: ['id'],
    where: 'id = ?',
    whereArgs: [id],
    limit: 1,
  )).isNotEmpty;

  /// What is said about an invoice beside its row, by invoice: the unconfirmed payments and the extras. Only `pending = 1`
  /// rows count (ruling P3-8 c): the feed row of a confirmed payment is already inside the server's `collected`, and that
  /// of a confirmed extra inside its `net`.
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
    final adj = feedTableFor('invoice_adjustments')!;
    final extras =
        [
          for (final r in await _db.query(
            adj.table,
            where: 'title IS NOT NULL',
          ))
            (
              d: adj.decodeData(r),
              id: r['id']! as String,
              own: r[kPendingColumn] == 1,
            ),
        ]..sort((a, b) {
          final c = (a.d['createdAt']! as String).compareTo(
            b.d['createdAt']! as String,
          );
          return c != 0 ? c : a.id.compareTo(b.id);
        });
    for (final (:d, :id, :own) in extras) {
      final stands = d['status'] == AdjustmentStatus.confirmed.wire;
      if (!stands && d[kRemovingKey] != true) continue;
      final cur = out[d['invoiceId']! as String] ??= _Pending(
        d['studentId']! as String,
        d['month']! as String,
      );
      final amount = Money.parse(d['delta']! as String);
      if (!stands) {
        cur.onNet = cur.onNet - amount;
        continue;
      }
      if (own) cur.onNet = cur.onNet + amount;
      cur.extras.add(
        InvoiceExtra(
          id: id,
          title: d['title']! as String,
          amount: amount,
          pending: own,
        ),
      );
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
      throw const CollectInputError('studentId', 'الطالب مش معروف');
    }
    final money = parseAmountInput(amount);
    await _checkMonth(month);
    if (!_methods.contains(method)) {
      throw const CollectInputError('method', 'طريقة الدفع دي مش مدعومة');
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

  // ---- reopen ----

  static final _uuidRe = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  static String _studentUuid(String studentId) {
    final sid = studentId.toLowerCase();
    if (!_uuidRe.hasMatch(sid)) {
      throw const CollectInputError('studentId', 'الطالب مش معروف');
    }
    return sid;
  }

  /// The (student, month) an invoice id stands for: the invoice row, or else the
  /// device's own unconfirmed payment for it (an invoice the feed has not
  /// delivered yet).
  Future<({String studentId, String month, InvoiceRow? row})> _invoiceKey(
    String invId,
  ) async {
    final id = invId.toLowerCase();
    final spec = feedTableFor('invoices')!;
    final rows = await _db.query(
      spec.table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final row = InvoiceRow.fromJson({
        'id': rows.first['id'],
        ...spec.decodeData(rows.first),
      });
      return (studentId: row.studentId, month: row.month, row: row);
    }
    final pending = (await _pendingByInvoice())[id];
    if (pending != null) {
      return (studentId: pending.studentId, month: pending.month, row: null);
    }
    throw const CollectInputError('invoice', 'الفاتورة مش موجودة');
  }

  static const _tooManyEvents = ReopenUnavailable(
    'الفاتورة عليها حركات أكتر من اللي ينفع يتبعت مرة واحدة',
  );
  static const _cannotListEvents = ReopenUnavailable(
    'مش قادرين نعرض مدفوعات الفاتورة دي على الموبايل، فماينفعش تتفتح تاني من هنا',
  );

  @override
  Future<ReopenSeen> reopenSeen(String invId) async {
    final key = await _invoiceKey(invId);
    final id = invId.toLowerCase();
    final spec = feedTableFor('payment_events')!;
    final rows = await _db.query(
      spec.table,
      where: 'invoice_id = ? AND kind IN (?, ?)',
      whereArgs: [id, 'payment', 'credit'],
      orderBy: 'effective_ts, id',
    );
    final row = key.row;
    final lastReopen = row?.lastReopenTs == null
        ? null
        : DateTime.parse(row!.lastReopenTs!).toUtc();
    final ids = <String>[];
    var authoritative = Money.zero;
    for (final r in rows) {
      final d = spec.decodeData(r);
      final isPending = r[kPendingColumn] == 1;
      if (isPending) {
        // Displayed in `displayCollected` whatever the reopen time.
        ids.add(r['id']! as String);
        continue;
      }
      final effective = DateTime.parse(d['effectiveTs']! as String).toUtc();
      if (lastReopen != null && effective.isBefore(lastReopen)) continue;
      ids.add(r['id']! as String);
      authoritative = authoritative + Money.parse(d['amount']! as String);
    }
    // The device's own unsent payments, by commandId, even when their projected
    // row is gone.
    for (final e in await _outbox.pending()) {
      if (e.type != 'payment.record') continue;
      final p = e.payloadMap;
      final sid = (p['studentId'] as String?)?.toLowerCase();
      final month = p['month'] as String?;
      if (sid == null || month == null) continue;
      if (invoiceId(sid, month) == id && !ids.contains(e.commandId)) {
        ids.add(e.commandId);
      }
    }
    // The events on the phone must explain the `collected` the invoice shows;
    // otherwise (no view_payments, a partial feed) the list is not the whole
    // truth and an empty or short one would flag everything the reopen voids.
    if (row != null && authoritative != row.collected) throw _cannotListEvents;
    if (ids.length > kMaxSeenEventIds) throw _tooManyEvents;
    final shown = (await invoices(
      studentId: key.studentId,
      month: key.month,
    )).where((v) => v.row.id == id).toList();
    final collected = shown.isEmpty
        ? (row?.collected ?? Money.zero)
        : shown.first.displayCollected;
    return ReopenSeen(eventIds: ids, collected: collected);
  }

  @override
  Future<void> reopen(String invId, {String? reason}) async {
    final key = await _invoiceKey(invId);
    await _checkMonth(key.month);
    final why = reason?.trim() ?? '';
    if (why.length > 500) {
      throw const CollectInputError('reason', 'السبب أطول من 500 حرف');
    }
    // Built at this moment: what the device displays when the teacher presses.
    final seen = await reopenSeen(invId);
    await _outbox.enqueue('payment.reopen', {
      'studentId': key.studentId,
      'month': key.month,
      'seenCollected': seen.collected.toWire(),
      'seenEventIds': seen.eventIds,
      if (why.isNotEmpty) 'reason': why,
    });
    _ticks.add(null);
  }

  // ---- conflicts, adjustments, credit ----

  Stream<T> _live<T>(Future<T> Function() read) {
    late StreamController<T> out;
    StreamSubscription<void>? own;
    StreamSubscription<void>? ext;
    Future<void> emit() async {
      try {
        final v = await read();
        if (!out.isClosed) out.add(v);
      } on Object catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController<T>(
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

  Future<List<Map<String, Object?>>> _all(
    String entity,
    String where,
    List<Object?> args,
  ) async {
    final spec = feedTableFor(entity)!;
    final rows = await _db.query(spec.table, where: where, whereArgs: args);
    return [
      for (final r in rows) {'id': r['id'], ...spec.decodeData(r)},
    ];
  }

  @override
  Stream<List<MoneyConflictRow>> watchConflicts() => _live(() async {
    final rows = await _all('money_conflicts', 'status = ?', ['open']);
    final out = [for (final j in rows) MoneyConflictRow.fromJson(j.cast())];
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  });

  @override
  Future<void> resolveConflict(String id, ConflictAction action) async {
    final rows = await _all('money_conflicts', 'id = ?', [id.toLowerCase()]);
    if (rows.isEmpty) {
      throw const CollectInputError('id', 'التعارض مش موجود');
    }
    final c = MoneyConflictRow.fromJson(rows.first.cast());
    if (c.status != MoneyConflictStatus.open) {
      throw const CollectInputError('id', 'التعارض اتحل قبل كده');
    }
    if (action == ConflictAction.restorePayment &&
        c.kind != MoneyConflictKind.voidedPayment) {
      throw const CollectInputError(
        'action',
        'الاسترجاع للدفعات اللي اتلغت بالتعارض بس',
      );
    }
    await _outbox.enqueue('money_conflict.resolve', {
      'id': c.id,
      'action': action.wire,
    });
    _ticks.add(null);
  }

  @override
  Stream<List<InvoiceAdjustmentRow>> watchAdjustments() => _live(() async {
    final rows = await _all('invoice_adjustments', 'status = ?', ['proposed']);
    final out = [for (final j in rows) InvoiceAdjustmentRow.fromJson(j.cast())];
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  });

  Future<void> _decide(String type, String id) async {
    final rows = await _all('invoice_adjustments', 'id = ?', [
      id.toLowerCase(),
    ]);
    if (rows.isEmpty) {
      throw const CollectInputError('id', 'التعديل مش موجود');
    }
    final a = InvoiceAdjustmentRow.fromJson(rows.first.cast());
    if (a.status != AdjustmentStatus.proposed) {
      throw const CollectInputError('id', 'التعديل ده اتبت فيه قبل كده');
    }
    await _outbox.enqueue(type, {'id': a.id});
    _ticks.add(null);
  }

  @override
  Future<void> confirmAdjustment(String id) =>
      _decide('invoice_adjustment.confirm', id);

  @override
  Future<void> dismissAdjustment(String id) =>
      _decide('invoice_adjustment.dismiss', id);

  @override
  Stream<Map<String, Money>> watchCredits() => _live(() async {
    final rows = await _all('student_credits', '1 = 1', const []);
    return {
      for (final j in rows)
        (j['studentId']! as String): Money.parse(j['balance']! as String),
    };
  });

  /// Whether a [type] (`credit.apply` / `credit.refund`) for [studentId] is still
  /// in the outbox (not yet acknowledged).
  Future<bool> hasPendingCredit(String studentId, String type) async {
    for (final e in await _outbox.pending()) {
      if (e.type == type && e.payloadMap['studentId'] == studentId) return true;
    }
    return false;
  }

  Future<void> _refuseDoubleCredit(String studentId, String type) async {
    if (await hasPendingCredit(studentId, type)) {
      throw const CollectInputError('amount', kCreditAlreadyQueuedMessage);
    }
  }

  @override
  Future<void> applyCredit({
    required String studentId,
    required String month,
    required String amount,
  }) async {
    final sid = _studentUuid(studentId);
    final money = parseAmountInput(amount);
    await _checkMonth(month);
    await _refuseDoubleCredit(sid, 'credit.apply');
    await _outbox.enqueue('credit.apply', {
      'studentId': sid,
      'month': month,
      'amount': money.toWire(),
    });
    _ticks.add(null);
  }

  @override
  Future<void> refundCredit({
    required String studentId,
    required String amount,
    String? note,
  }) async {
    final sid = _studentUuid(studentId);
    final money = parseAmountInput(amount);
    final n = note?.trim() ?? '';
    if (n.length > 500) {
      throw const CollectInputError('note', 'الملاحظة أطول من 500 حرف');
    }
    await _refuseDoubleCredit(sid, 'credit.refund');
    await _outbox.enqueue('credit.refund', {
      'studentId': sid,
      'amount': money.toWire(),
      if (n.isNotEmpty) 'note': n,
    });
    _ticks.add(null);
  }

  // ---- invoice edits ----

  Future<String> _keyed(String studentId, String month) async {
    final sid = _studentUuid(studentId);
    await _checkMonth(month);
    return sid;
  }

  @override
  Future<void> createInvoice({
    required String studentId,
    required String month,
  }) async {
    final sid = await _keyed(studentId, month);
    await _outbox.enqueue('invoice.create', {'studentId': sid, 'month': month});
    _ticks.add(null);
  }

  @override
  Future<void> cancelInvoice({
    required String studentId,
    required String month,
    String? reason,
  }) async {
    final sid = await _keyed(studentId, month);
    final why = reason?.trim() ?? '';
    if (why.length > 200) {
      throw const CollectInputError('reason', 'السبب أطول من 200 حرف');
    }
    await _outbox.enqueue('invoice.cancel', {
      'studentId': sid,
      'month': month,
      if (why.isNotEmpty) 'reason': why,
    });
    _ticks.add(null);
  }

  @override
  Future<void> uncancelInvoice({
    required String studentId,
    required String month,
  }) async {
    final sid = await _keyed(studentId, month);
    await _outbox.enqueue('invoice.uncancel', {
      'studentId': sid,
      'month': month,
    });
    _ticks.add(null);
  }

  @override
  Future<void> adjustInvoice({
    required String studentId,
    required String month,
    required String delta,
    required String reason,
  }) async {
    final sid = await _keyed(studentId, month);
    final d = parseDeltaInput(delta);
    final why = reason.trim();
    if (why.isEmpty) {
      throw const CollectInputError('reason', 'اكتب سبب التعديل');
    }
    if (why.length > 200) {
      throw const CollectInputError('reason', 'السبب أطول من 200 حرف');
    }
    await _outbox.enqueue('invoice.adjust', {
      'studentId': sid,
      'month': month,
      'delta': d.toWire(),
      'reason': why,
    });
    _ticks.add(null);
  }

  @override
  Future<List<String>> addExtra({
    required List<String> studentIds,
    required String month,
    required String title,
    required String amount,
  }) async {
    final name = title.trim();
    if (name.isEmpty) {
      throw const CollectInputError('title', 'اكتب هو إيه: ملزمة، كتاب…');
    }
    if (name.length > kMaxExtraTitle) {
      throw const CollectInputError(
        'title',
        'الاسم أطول من $kMaxExtraTitle حرف',
      );
    }
    final money = parseAmountInput(amount);
    await _checkMonth(month);
    final ids = [for (final s in studentIds) _studentUuid(s)];
    final out = <String>[];
    for (final sid in ids) {
      out.add(
        await _outbox.enqueue('invoice.add_extra', {
          'studentId': sid,
          'month': month,
          'title': name,
          'amount': money.toWire(),
        }),
      );
    }
    _ticks.add(null);
    return out;
  }

  @override
  Future<void> removeExtra(String id) async {
    await _outbox.enqueue('invoice.remove_extra', {'id': id.toLowerCase()});
    _ticks.add(null);
  }

  // ---- billing calendar ----

  @override
  Stream<Map<String, int>> watchCalendar() => _live(() async {
    final rows = await _all('billing_calendar', '1 = 1', const []);
    return {
      for (final j in rows) (j['month']! as String): j['percent']! as int,
    };
  });

  @override
  Future<void> setCalendar(String month, int percent) async {
    await _checkMonth(month);
    if (percent < 0 || percent > 100) {
      throw const CollectInputError('percent', 'النسبة من 0 لـ 100');
    }
    await _outbox.enqueue('billing_calendar.set', {
      'month': month,
      'percent': percent,
    });
    _ticks.add(null);
  }

  // ---- month report (online) ----

  @override
  Future<MoneyReport> monthReport(String month) async {
    final api = _reports;
    if (api == null) {
      throw const MoneyReportException('التقرير محتاج اتصال بالإنترنت');
    }
    try {
      return await api.money(month);
    } on NetworkException {
      throw const MoneyReportException(
        'مفيش اتصال بالإنترنت. التقرير بيتحمّل من النت بس.',
        offline: true,
      );
    } on ApiException catch (e) {
      throw MoneyReportException(
        e.status == 403
            ? 'معندكش صلاحية تشوف التقارير'
            : 'مقدرناش نحمّل التقرير. جرّب تاني.',
      );
    } on Object {
      throw const MoneyReportException('مقدرناش نحمّل التقرير. جرّب تاني.');
    }
  }

  /// `YYYY-MM`, `2020-01` up to the tenant's current month + 2.
  Future<void> _checkMonth(String month) async {
    final m = RegExp(r'^(\d{4})-(0[1-9]|1[0-2])$').firstMatch(month);
    const bad = CollectInputError('month', 'الشهر مش مظبوط');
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

  /// The payments that wait, and how many.
  Money sum = Money.zero;
  int count = 0;

  final extras = <InvoiceExtra>[];

  /// What this device's own extras change in the server's `net`.
  Money onNet = Money.zero;

  bool get isPending => count > 0 || extras.any((x) => x.pending);
}
