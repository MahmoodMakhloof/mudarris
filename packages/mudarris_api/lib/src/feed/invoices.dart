import '../core/money.dart';
import 'feed_enums.dart';
import 'feed_json.dart';

/// An `invoices` feed row (`view_invoices`). The derived money (`collected`, `overpaid`,
/// `remaining`, `status`) is authoritative: never recompute it from events. `overdue` is
/// never stored; derive it locally.
class InvoiceRow extends FeedRow {
  InvoiceRow.fromJson(this.raw)
    : id = raw['id'] as String,
      studentId = raw['studentId'] as String,
      month = raw['month'] as String,
      groupId = raw['groupId'] as String?,
      mode = BillingMode.decode(raw['mode']),
      sessionCount = raw['sessionCount'] as int?,
      pricing = jsonMapOrNull(raw['pricing']),
      gross = money(raw['gross']),
      discount = money(raw['discount']),
      adjustmentsTotal = money(raw['adjustmentsTotal']),
      net = money(raw['net']),
      collected = money(raw['collected']),
      overpaid = money(raw['overpaid']),
      remaining = money(raw['remaining']),
      status = InvoiceStatus.decode(raw['status']),
      lastReopenTs = raw['lastReopenTs'] as String?,
      issuedOn = raw['issuedOn'] as String,
      dueOn = raw['dueOn'] as String,
      origin = InvoiceOrigin.decode(raw['origin']),
      cancelledAt = raw['cancelledAt'] as String?,
      cancelReason = CancelReason.decode(raw['cancelReason']),
      updatedAt = raw['updatedAt'] as String;

  @override
  final Map<String, dynamic> raw;

  /// `invoiceId(studentId, month)`.
  @override
  final String id;
  final String studentId;

  /// `YYYY-MM`.
  final String month;
  final String? groupId;
  final BillingMode mode;
  final int? sessionCount;

  /// The pricing snapshot object, as sent.
  final Map<String, dynamic>? pricing;
  final Money gross;
  final Money discount;
  final Money adjustmentsTotal;
  final Money net;
  final Money collected;
  final Money overpaid;

  /// `0.00` when cancelled.
  final Money remaining;
  final InvoiceStatus status;
  final String? lastReopenTs;
  final String issuedOn;
  final String dueOn;
  final InvoiceOrigin origin;
  final String? cancelledAt;
  final CancelReason? cancelReason;
  final String updatedAt;

  @override
  Map<String, Enum?> get enumFields => {
    'mode': mode,
    'status': status,
    'origin': origin,
    'cancelReason': cancelReason,
  };
}
