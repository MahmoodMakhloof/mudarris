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
  final left = row.net - shown;
  return InvoiceView(
    row: row,
    pendingCollected: p,
    displayCollected: shown,
    displayRemaining: left.isNegative ? Money.zero : left,
    overdue: overdue,
    pendingCount: p.piastres > 0 ? 1 : 0,
  );
}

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
  Object? collectError;
  Object? invoicesError;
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
}
