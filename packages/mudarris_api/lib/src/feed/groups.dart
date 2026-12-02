import '../core/money.dart';
import 'feed_enums.dart';
import 'feed_json.dart';
import 'schedule_item.dart';

/// A `groups` feed row (`view_groups`). `status` includes `deleted` (soft delete).
class GroupRow extends FeedRow {
  GroupRow.fromJson(this.raw)
    : id = raw['id'] as String,
      name = raw['name'] as String,
      subject = raw['subject'] as String,
      stage = Stage.decode(raw['stage']),
      gradeYear = raw['gradeYear'] as String,
      schedule = mapList(raw['schedule'], ScheduleItem.fromJson),
      maxStudents = raw['maxStudents'] as int?,
      billingMode = BillingMode.decode(raw['billingMode']),
      pricePerMonth = moneyOrNull(raw['pricePerMonth']),
      pricePerSession = moneyOrNull(raw['pricePerSession']),
      isOnline = raw['isOnline'] as bool,
      color = raw['color'] as String?,
      sortOrder = raw['sortOrder'] as int,
      status = GroupStatus.decode(raw['status']);

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String name;
  final String subject;
  final Stage stage;

  /// A grade key such as `3rd_preparatory`.
  final String gradeYear;
  final List<ScheduleItem> schedule;
  final int? maxStudents;
  final BillingMode billingMode;
  final Money? pricePerMonth;
  final Money? pricePerSession;
  final bool isOnline;

  /// `#RRGGBB` uppercase, or null.
  final String? color;
  final int sortOrder;
  final GroupStatus status;

  @override
  Map<String, Enum?> get enumFields => {
    'stage': stage,
    'billingMode': billingMode,
    'status': status,
  };
}
