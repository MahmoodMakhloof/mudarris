import 'feed_json.dart';

/// Subscription status as the server sends it; a newer value decodes to [unknown].
enum SubStatus implements WireEnum {
  trial('trial'),
  active('active'),
  pastDue('past_due'),
  suspended('suspended'),
  cancelled('cancelled'),
  unknown('');

  const SubStatus(this.wire);
  @override
  final String wire;
  static SubStatus decode(Object? v) => decodeEnum(values, v, unknown);
}

DateTime? _date(Object? v) => v == null ? null : DateTime.parse(v as String);

/// The `tenant_billing_summary` feed row (any staff; id = tenant id): the plan, status and
/// limits the app needs offline. No usage (the app counts local students).
class BillingSummary extends FeedRow {
  BillingSummary.fromJson(this.raw)
    : id = raw['id'] as String,
      planCode = raw['planCode'] as String,
      // A row kept on the device from before the server sent names has only the code.
      planName = (raw['planName'] ?? raw['planCode']) as String,
      status = SubStatus.decode(raw['status']),
      trialEndsAt = _date(raw['trialEndsAt']),
      currentPeriodEnd = _date(raw['currentPeriodEnd']),
      cancelAtPeriodEnd = raw['cancelAtPeriodEnd'] as bool? ?? false,
      pastDueSince = _date(raw['pastDueSince']),
      maxStudents = raw['maxStudents'] as int?,
      maxAssistants = raw['maxAssistants'] as int;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;

  /// Any code the server made up: show [planName], never this.
  final String planCode;
  final String planName;
  final SubStatus status;
  final DateTime? trialEndsAt;
  final DateTime? currentPeriodEnd;
  final bool cancelAtPeriodEnd;
  final DateTime? pastDueSince;

  /// Null = unlimited.
  final int? maxStudents;
  final int maxAssistants;

  @override
  Map<String, Enum?> get enumFields => {'status': status};
}
