import '../core/money.dart';
import 'feed_json.dart';

/// A `student_credits` feed row (`view_payments`). Keyed by the student id.
class StudentCreditRow extends FeedRow {
  StudentCreditRow.fromJson(this.raw)
    : studentId = raw['studentId'] as String,
      balance = money(raw['balance']);

  @override
  final Map<String, dynamic> raw;
  final String studentId;

  /// Signed: a reopen may take it negative.
  final Money balance;

  /// The feed id is the student id.
  @override
  String get id => studentId;
}
