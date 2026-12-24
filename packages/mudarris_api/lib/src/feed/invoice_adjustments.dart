import '../core/money.dart';
import 'feed_enums.dart';
import 'feed_json.dart';

/// An `invoice_adjustments` feed row (`view_invoices`). At most one `proposed` per invoice.
class InvoiceAdjustmentRow extends FeedRow {
  InvoiceAdjustmentRow.fromJson(this.raw)
    : id = raw['id'] as String,
      invoiceId = raw['invoiceId'] as String,
      studentId = raw['studentId'] as String,
      month = raw['month'] as String,
      kind = AdjustmentKind.decode(raw['kind']),
      delta = money(raw['delta']),
      proposedGross = moneyOrNull(raw['proposedGross']),
      proposedDiscount = moneyOrNull(raw['proposedDiscount']),
      reason = AdjustmentReason.decode(raw['reason']),
      note = raw['note'] as String?,
      title = raw['title'] as String?,
      status = AdjustmentStatus.decode(raw['status']),
      createdBy = raw['createdBy'] as String?,
      decidedBy = raw['decidedBy'] as String?,
      decidedAt = raw['decidedAt'] as String?,
      createdAt = raw['createdAt'] as String;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String invoiceId;
  final String studentId;
  final String month;
  final AdjustmentKind kind;

  /// Signed, never zero.
  final Money delta;

  /// Null for `manual`.
  final Money? proposedGross;
  final Money? proposedDiscount;
  final AdjustmentReason reason;
  final String? note;

  /// An extra (`invoice.add_extra`): its name, which the family reads too. Taken off again it is `dismissed`.
  final String? title;
  final AdjustmentStatus status;

  /// Null = the system.
  final String? createdBy;
  final String? decidedBy;
  final String? decidedAt;
  final String createdAt;

  @override
  Map<String, Enum?> get enumFields => {
    'kind': kind,
    'reason': reason,
    'status': status,
  };
}
