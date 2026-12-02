import '../core/money.dart';
import 'feed_enums.dart';
import 'feed_json.dart';

/// A `money_conflicts` feed row (`view_payments`); resolved with `money_conflict.resolve`.
class MoneyConflictRow extends FeedRow {
  MoneyConflictRow.fromJson(this.raw)
    : id = raw['id'] as String,
      studentId = raw['studentId'] as String,
      invoiceId = raw['invoiceId'] as String?,
      kind = MoneyConflictKind.decode(raw['kind']),
      amount = money(raw['amount']),
      paymentEventId = raw['paymentEventId'] as String?,
      status = MoneyConflictStatus.decode(raw['status']),
      resolution = MoneyConflictResolution.decode(raw['resolution']),
      resolvedBy = raw['resolvedBy'] as String?,
      resolvedAt = raw['resolvedAt'] as String?,
      acknowledgedAmount = moneyOrNull(raw['acknowledgedAmount']),
      eventIds = stringListOrNull(raw['eventIds']),
      acknowledgedEventIds = stringListOrNull(raw['acknowledgedEventIds']),
      createdAt = raw['createdAt'] as String;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String studentId;
  final String? invoiceId;
  final MoneyConflictKind kind;
  final Money amount;
  final String? paymentEventId;
  final MoneyConflictStatus status;
  final MoneyConflictResolution? resolution;
  final String? resolvedBy;
  final String? resolvedAt;
  final Money? acknowledgedAmount;

  /// `voided_payment` only: the payment event ids it covers.
  final List<String>? eventIds;

  /// `voided_payment` resolved `acknowledged` only.
  final List<String>? acknowledgedEventIds;
  final String createdAt;

  @override
  Map<String, Enum?> get enumFields => {
    'kind': kind,
    'status': status,
    'resolution': resolution,
  };
}
