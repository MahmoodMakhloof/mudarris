import 'dart:async';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';

Map<String, dynamic> _invoice(
  String studentId,
  String month, {
  required String net,
  required String collected,
  required String status,
  required String dueOn,
}) {
  final left = Money.parse(net) - Money.parse(collected);
  return {
    'id': invoiceId(studentId, month),
    'studentId': studentId,
    'month': month,
    'groupId': null,
    'mode': 'monthly',
    'sessionCount': null,
    'pricing': null,
    'gross': net,
    'discount': '0.00',
    'adjustmentsTotal': '0.00',
    'net': net,
    'collected': collected,
    'overpaid': '0.00',
    'remaining': (left.isNegative ? Money.zero : left).toWire(),
    'status': status,
    'lastReopenTs': null,
    'issuedOn': '$month-01',
    'dueOn': dueOn,
    'origin': 'job',
    'cancelledAt': null,
    'cancelReason': null,
    'updatedAt': '2026-12-01T00:00:00.000Z',
  };
}

/// An [InvoiceView] with the overlay computed like the repository does.
InvoiceView invoiceView(
  String studentId,
  String month, {
  String net = '300.00',
  String collected = '0.00',
  String pending = '0.00',
  String status = 'pending',
  String? dueOn,
  bool overdue = false,
  List<InvoiceExtra> extras = const [],
}) {
  final row = InvoiceRow.fromJson(
    _invoice(
      studentId,
      month,
      net: net,
      collected: collected,
      status: status,
      dueOn: dueOn ?? '$month-28',
    ),
  );
  final p = Money.parse(pending);
  final shown = row.collected + p;
  // Confirmed ones are in the net already.
  final all = extras
      .where((x) => x.pending)
      .fold(row.net, (s, x) => s + x.amount);
  final left = all - shown;
  return InvoiceView(
    row: row,
    pendingCollected: p,
    displayCollected: shown,
    displayRemaining: left.isNegative ? Money.zero : left,
    overdue: overdue,
    pendingCount: p.piastres > 0 ? 1 : 0,
    extras: extras,
    displayNet: all,
  );
}

InvoiceExtra extra(
  String id,
  String title,
  String amount, {
  bool pending = false,
}) => InvoiceExtra(
  id: id,
  title: title,
  amount: Money.parse(amount),
  pending: pending,
);

/// A [MoneyAccess] over an in-memory list; records every collect. [gate] holds a
/// collect open until completed (to test double taps).
class FakeMoneyAccess implements MoneyAccess {
  FakeMoneyAccess({this.todayValue = '2026-12-04', List<InvoiceView>? initial})
    : views = [...?initial];

  String todayValue;
  List<InvoiceView> views;
  final collected =
      <
        ({
          String studentId,
          String month,
          String amount,
          PaymentMethod method,
          String? note,
        })
      >[];
  Completer<void>? gate;

  /// Re-emits the lists (after a test changed them directly).
  void notify() => _changes.add(null);
  Object? collectError;
  Object? invoicesError;
  bool conflictsError = false;
  final _changes = StreamController<void>.broadcast(sync: true);

  @override
  Future<String> today() async => todayValue;

  List<InvoiceView> _filter(
    String? month,
    String? studentId,
    Set<InvoiceStatus>? statuses,
  ) => [
    for (final v in views)
      if ((month == null || v.row.month == month) &&
          (studentId == null || v.row.studentId == studentId) &&
          (statuses == null || statuses.contains(v.row.status)))
        v,
  ];

  @override
  Future<List<InvoiceView>> invoices({
    String? month,
    String? studentId,
    Set<InvoiceStatus>? statuses,
  }) async {
    if (invoicesError != null) throw invoicesError!;
    return _filter(month, studentId, statuses);
  }

  @override
  Stream<List<InvoiceView>> watchInvoices({
    String? month,
    String? studentId,
    Set<InvoiceStatus>? statuses,
  }) async* {
    yield _filter(month, studentId, statuses);
    await for (final _ in _changes.stream) {
      yield _filter(month, studentId, statuses);
    }
  }

  @override
  Future<void> collect({
    required String studentId,
    required String month,
    required String amount,
    PaymentMethod method = PaymentMethod.cash,
    String? note,
  }) async {
    final g = gate;
    if (g != null) await g.future;
    if (collectError != null) throw collectError!;
    // Same validation as the real repository, so the sheet's messages are real.
    final money = parseAmountInput(amount);
    collected.add((
      studentId: studentId,
      month: month,
      amount: money.toWire(),
      method: method,
      note: note,
    ));
    views = [
      for (final v in views)
        if (v.row.studentId == studentId &&
            v.row.month == month &&
            v.isPlaceholder)
          InvoiceView.placeholder(
            studentId,
            month,
            pendingCollected: v.pendingCollected + money,
            pendingCount: v.pendingCount + 1,
          )
        else if (v.row.studentId == studentId && v.row.month == month)
          invoiceView(
            studentId,
            month,
            net: v.row.net.toWire(),
            collected: v.row.collected.toWire(),
            pending: (v.pendingCollected + money).toWire(),
            status: v.row.status.wire,
            dueOn: v.row.dueOn,
            overdue: v.overdue,
          )
        else
          v,
    ];
    _changes.add(null);
  }

  // ---- Task 23 ----

  /// What [reopenSeen] answers; [reopenSeenError] makes it throw.
  ReopenSeen? seen;
  Object? reopenSeenError;
  Object? actionError;
  Completer<void>? actionGate;
  final reopens = <({String invoiceId, String? reason})>[];
  final resolutions = <({String id, ConflictAction action})>[];
  final decisions = <String>[];
  final creditApplies = <({String studentId, String month, String amount})>[];
  final creditRefunds = <({String studentId, String amount, String? note})>[];
  final invoiceCalls = <String>[];

  /// What [addExtra] was asked for, and the ids given to [removeExtra].
  final extrasAdded =
      <({List<String> students, String month, String title, String amount})>[];
  final extrasRemoved = <String>[];
  final calendarSets = <(String, int)>[];
  List<MoneyConflictRow> conflicts = [];
  List<InvoiceAdjustmentRow> adjustments = [];
  Map<String, Money> credits = {};
  Map<String, int> calendar = {};
  MoneyReport? report;
  Object? reportError;
  final reportCalls = <String>[];

  Future<void> _gate() async {
    final g = actionGate;
    if (g != null) await g.future;
    if (actionError != null) throw actionError!;
  }

  @override
  Future<ReopenSeen> reopenSeen(String invoiceId) async {
    if (reopenSeenError != null) throw reopenSeenError!;
    return seen ?? const ReopenSeen(eventIds: [], collected: Money.zero);
  }

  @override
  Future<void> reopen(String invoiceId, {String? reason}) async {
    await _gate();
    reopens.add((invoiceId: invoiceId, reason: reason));
  }

  @override
  Stream<List<MoneyConflictRow>> watchConflicts() async* {
    if (conflictsError) throw StateError('conflicts feed failed');
    yield [...conflicts];
    await for (final _ in _changes.stream) {
      yield [...conflicts];
    }
  }

  @override
  Future<void> resolveConflict(String id, ConflictAction action) async {
    await _gate();
    resolutions.add((id: id, action: action));
    conflicts = [
      for (final c in conflicts)
        if (c.id != id) c,
    ];
    _changes.add(null);
  }

  @override
  Stream<List<InvoiceAdjustmentRow>> watchAdjustments() async* {
    yield [...adjustments];
    await for (final _ in _changes.stream) {
      yield [...adjustments];
    }
  }

  @override
  Future<void> confirmAdjustment(String id) async {
    await _gate();
    decisions.add('confirm:$id');
    adjustments = [
      for (final a in adjustments)
        if (a.id != id) a,
    ];
    _changes.add(null);
  }

  @override
  Future<void> dismissAdjustment(String id) async {
    await _gate();
    decisions.add('dismiss:$id');
    adjustments = [
      for (final a in adjustments)
        if (a.id != id) a,
    ];
    _changes.add(null);
  }

  @override
  Stream<Map<String, Money>> watchCredits() async* {
    yield {...credits};
    await for (final _ in _changes.stream) {
      yield {...credits};
    }
  }

  @override
  Future<void> applyCredit({
    required String studentId,
    required String month,
    required String amount,
  }) async {
    await _gate();
    final m = parseAmountInput(amount);
    creditApplies.add((studentId: studentId, month: month, amount: m.toWire()));
  }

  @override
  Future<void> refundCredit({
    required String studentId,
    required String amount,
    String? note,
  }) async {
    await _gate();
    final m = parseAmountInput(amount);
    creditRefunds.add((studentId: studentId, amount: m.toWire(), note: note));
  }

  @override
  Future<List<String>> addExtra({
    required List<String> studentIds,
    required String month,
    required String title,
    required String amount,
  }) async {
    await _gate();
    if (title.trim().isEmpty) {
      throw const CollectInputError('title', 'اكتب هو إيه: ملزمة، كتاب…');
    }
    final m = parseAmountInput(amount);
    extrasAdded.add((
      students: studentIds,
      month: month,
      title: title.trim(),
      amount: m.toWire(),
    ));
    return [for (final s in studentIds) 'extra:$s'];
  }

  @override
  Future<void> removeExtra(String id) async {
    await _gate();
    extrasRemoved.add(id);
  }

  @override
  Future<void> createInvoice({
    required String studentId,
    required String month,
  }) async {
    await _gate();
    invoiceCalls.add('create:$studentId:$month');
  }

  @override
  Future<void> cancelInvoice({
    required String studentId,
    required String month,
    String? reason,
  }) async {
    await _gate();
    invoiceCalls.add('cancel:$studentId:$month:${reason ?? ''}');
  }

  @override
  Future<void> uncancelInvoice({
    required String studentId,
    required String month,
  }) async {
    await _gate();
    invoiceCalls.add('uncancel:$studentId:$month');
  }

  @override
  Future<void> adjustInvoice({
    required String studentId,
    required String month,
    required String delta,
    required String reason,
  }) async {
    await _gate();
    // Same validation as the real repository, so the dialog's messages are real.
    final d = parseDeltaInput(delta);
    final why = reason.trim();
    if (why.isEmpty) {
      throw const CollectInputError('reason', 'اكتب سبب التعديل');
    }
    invoiceCalls.add('adjust:$studentId:$month:${d.toWire()}:$why');
  }

  @override
  Stream<Map<String, int>> watchCalendar() async* {
    yield {...calendar};
    await for (final _ in _changes.stream) {
      yield {...calendar};
    }
  }

  @override
  Future<void> setCalendar(String month, int percent) async {
    await _gate();
    calendarSets.add((month, percent));
    if (percent == 100) {
      calendar.remove(month);
    } else {
      calendar[month] = percent;
    }
    _changes.add(null);
  }

  @override
  Future<MoneyReport> monthReport(String month) async {
    reportCalls.add(month);
    if (reportError != null) throw reportError!;
    return report!;
  }
}

String _u(int i) =>
    '00000000-0000-4000-8000-${i.toRadixString(16).padLeft(12, '0')}';

/// An open `money_conflicts` row.
MoneyConflictRow conflictRow(
  String studentId, {
  int n = 1,
  String kind = 'overpayment',
  String amount = '50.00',
  String? invoice,
}) => MoneyConflictRow.fromJson({
  'id': _u(900 + n),
  'studentId': studentId,
  'invoiceId': invoice,
  'kind': kind,
  'amount': amount,
  'paymentEventId': null,
  'status': 'open',
  'resolution': null,
  'resolvedBy': null,
  'resolvedAt': null,
  'acknowledgedAmount': null,
  'eventIds': kind == 'voided_payment' ? [_u(1)] : null,
  'acknowledgedEventIds': null,
  'createdAt': '2026-12-01T09:00:00.000Z',
});

/// A `proposed` `invoice_adjustments` row.
InvoiceAdjustmentRow adjustmentRow(
  String studentId, {
  int n = 1,
  String month = '2026-12',
  String delta = '20.00',
  String reason = 'rules_changed',
}) => InvoiceAdjustmentRow.fromJson({
  'id': _u(800 + n),
  'invoiceId': invoiceId(studentId, month),
  'studentId': studentId,
  'month': month,
  'kind': 'rules',
  'delta': delta,
  'proposedGross': '320.00',
  'proposedDiscount': '0.00',
  'reason': reason,
  'note': null,
  'status': 'proposed',
  'createdBy': null,
  'decidedBy': null,
  'decidedAt': null,
  'createdAt': '2026-12-01T09:00:00.000Z',
});
