import 'feed_json.dart';

/// A `billing_calendar` feed row (`view_invoices`); a full month has no row.
class BillingCalendarRow extends FeedRow {
  BillingCalendarRow.fromJson(this.raw)
    : id = raw['id'] as String,
      month = raw['month'] as String,
      percent = raw['percent'] as int;

  @override
  final Map<String, dynamic> raw;

  /// `calendarRowId(month)`.
  @override
  final String id;
  final String month;

  /// 0..100.
  final int percent;
}
