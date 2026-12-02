import '../core/money.dart';
import 'feed_enums.dart';
import 'feed_json.dart';

/// A `payment_events` feed row (`view_payments`); append-only. Its id is the `commandId`
/// that created it. A `payment`/`credit` event counts toward its invoice iff the invoice's
/// `lastReopenTs` is null or `effectiveTs >= lastReopenTs`.
class PaymentEventRow extends FeedRow {
  PaymentEventRow.fromJson(this.raw)
    : id = raw['id'] as String,
      studentId = raw['studentId'] as String,
      invoiceId = raw['invoiceId'] as String?,
      month = raw['month'] as String?,
      kind = PaymentEventKind.decode(raw['kind']),
      amount = moneyOrNull(raw['amount']),
      method = PaymentMethod.decode(raw['method']),
      note = raw['note'] as String?,
      seenCollected = moneyOrNull(raw['seenCollected']),
      seenEventIds = stringListOrNull(raw['seenEventIds']),
      restoresEventId = raw['restoresEventId'] as String?,
      clientTs = raw['clientTs'] as String,
      effectiveTs = raw['effectiveTs'] as String,
      receivedAt = raw['receivedAt'] as String,
      actorId = raw['actorId'] as String;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String studentId;
  final String? invoiceId;
  final String? month;
  final PaymentEventKind kind;

  /// Null for `reopen`.
  final Money? amount;

  /// Null for credit / reopen / refund.
  final PaymentMethod? method;
  final String? note;

  /// `reopen` only.
  final Money? seenCollected;

  /// `reopen` only.
  final List<String>? seenEventIds;

  /// On a `restore` payment: the voided event it re-adds.
  final String? restoresEventId;
  final String clientTs;
  final String effectiveTs;
  final String receivedAt;
  final String actorId;

  @override
  Map<String, Enum?> get enumFields => {'kind': kind, 'method': method};
}
