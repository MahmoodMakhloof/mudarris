import '../core/money.dart';
import 'feed_json.dart';

/// What an expense was for.
enum ExpenseCategory implements WireEnum {
  rent('rent'),
  staff('staff'),
  printing('printing'),
  transport('transport'),
  other('other'),
  unknown('');

  const ExpenseCategory(this.wire);
  @override
  final String wire;
  static ExpenseCategory decode(Object? v) => decodeEnum(values, v, unknown);
}

/// An `expenses` feed row (`view_reports`).
class ExpenseRow extends FeedRow {
  ExpenseRow.fromJson(this.raw)
    : id = raw['id'] as String,
      date = raw['date'] as String,
      category = ExpenseCategory.decode(raw['category']),
      amount = money(raw['amount']),
      note = raw['note'] as String?,
      createdBy = raw['createdBy'] as String?;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;

  /// `YYYY-MM-DD`.
  final String date;
  final ExpenseCategory category;
  final Money amount;
  final String? note;
  final String? createdBy;

  @override
  Map<String, Enum?> get enumFields => {'category': category};
}
