import 'feed_json.dart';

/// A `pending_registrations` feed row (`view_students`): a public sign-up waiting for the teacher.
class PendingRegistrationRow extends FeedRow {
  PendingRegistrationRow.fromJson(this.raw)
    : id = raw['id'] as String,
      name = raw['name'] as String,
      gradeYear = raw['gradeYear'] as String,
      phone = raw['phone'] as String?,
      parentPhone = raw['parentPhone'] as String,
      areaName = raw['areaName'] as String,
      exemptionReason = raw['exemptionReason'] as String?,
      submittedAt = raw['submittedAt'] as String;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String name;
  final String gradeYear;
  final String? phone;
  final String parentPhone;
  final String areaName;
  final String? exemptionReason;
  final String submittedAt;
}
