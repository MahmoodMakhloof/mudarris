import '../core/money.dart';
import 'feed_enums.dart';
import 'feed_json.dart';
import 'schedule_item.dart';

/// A `students` feed row (`view_students`). Soft-deleted students arrive as upserts with [deletedAt].
class StudentRow extends FeedRow {
  StudentRow.fromJson(this.raw)
    : id = raw['id'] as String,
      name = raw['name'] as String,
      cardCode = raw['cardCode'] as String,
      phone = raw['phone'] as String?,
      parentName = raw['parentName'] as String?,
      parentPhone = raw['parentPhone'] as String?,
      groupId = raw['groupId'] as String?,
      discountType = DiscountType.decode(raw['discountType']),
      discountValue = money(raw['discountValue']),
      discountIsPercent = raw['discountIsPercent'] as bool,
      exemptionReason = raw['exemptionReason'] as String?,
      familyId = raw['familyId'] as String?,
      isPrivate = raw['isPrivate'] as bool,
      customMonthlyFee = moneyOrNull(raw['customMonthlyFee']),
      privateSchedule = raw['privateSchedule'] == null
          ? null
          : mapList(raw['privateSchedule'], ScheduleItem.fromJson),
      status = StudentStatus.decode(raw['status']),
      notes = raw['notes'] as String?,
      joinDate = raw['joinDate'] as String?,
      deletedAt = raw['deletedAt'] as String?,
      overLimitAt = raw['overLimitAt'] as String?,
      updatedAt = raw['updatedAt'] as String;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String name;
  final String cardCode;
  final String? phone;
  final String? parentName;
  final String? parentPhone;
  final String? groupId;
  final DiscountType discountType;

  /// A percent (0..100, as money digits) when [discountIsPercent], else an amount.
  final Money discountValue;
  final bool discountIsPercent;
  final String? exemptionReason;
  final String? familyId;
  final bool isPrivate;
  final Money? customMonthlyFee;
  final List<ScheduleItem>? privateSchedule;
  final StudentStatus status;
  final String? notes;

  /// `YYYY-MM-DD`.
  final String? joinDate;

  /// ISO timestamp, or null while the student is not deleted.
  final String? deletedAt;

  /// ISO timestamp when the student was created or re-activated past the plan limit
  /// (accepted offline, flagged, never cleared); null otherwise or from an older server.
  final String? overLimitAt;
  final String updatedAt;

  bool get isDeleted => deletedAt != null;

  /// Created past the plan limit.
  bool get isOverLimit => overLimitAt != null;

  @override
  Map<String, Enum?> get enumFields => {
    'discountType': discountType,
    'status': status,
  };
}
