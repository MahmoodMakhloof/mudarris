import '../core/money.dart';
import '../http/api_client.dart';

class MoneyReportCounts {
  MoneyReportCounts.fromJson(Map<String, dynamic> json)
    : invoices = json['invoices'] as int,
      paid = json['paid'] as int,
      partial = json['partial'] as int,
      pending = json['pending'] as int,
      overdue = json['overdue'] as int,
      cancelled = json['cancelled'] as int;

  /// Non-cancelled invoices; [paid], [partial], [pending] and [overdue] partition them.
  final int invoices;
  final int paid;
  final int partial;
  final int pending;
  final int overdue;
  final int cancelled;
}

/// `GET /reports/money?month=YYYY-MM`. `expected == collected + outstanding` always.
class MoneyReport {
  MoneyReport.fromJson(Map<String, dynamic> json)
    : month = json['month'] as String,
      expected = Money.parse(json['expected'] as String),
      collected = Money.parse(json['collected'] as String),
      outstanding = Money.parse(json['outstanding'] as String),
      overdueOutstanding = Money.parse(json['overdueOutstanding'] as String),
      creditTotal = Money.parse(json['creditTotal'] as String),
      counts = MoneyReportCounts.fromJson(
        (json['counts'] as Map).cast<String, dynamic>(),
      );

  final String month;
  final Money expected;
  final Money collected;
  final Money outstanding;
  final Money overdueOutstanding;

  /// Tenant-wide positive credit balances (not month-specific).
  final Money creditTotal;
  final MoneyReportCounts counts;
}

/// `/reports` (permission `view_reports`).
class ReportsApi {
  ReportsApi(this._api);

  final ApiClient _api;

  static final _month = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

  Future<MoneyReport> money(String month) async {
    if (!_month.hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'must be YYYY-MM');
    }
    final r = await _api.send('GET', '/reports/money', query: {'month': month});
    return MoneyReport.fromJson(r.jsonMap);
  }
}
