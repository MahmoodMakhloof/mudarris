import '../classes/classes_on.dart';
import 'feed_json.dart';

/// A `class_days` feed row (`view_groups`): one class of a group on one day, beyond who came. Its id is the natural key
/// `classDayId(group, date)`.
class ClassDayRow extends FeedRow {
  ClassDayRow.fromJson(this.raw)
    : id = raw['id'] as String,
      groupId = raw['groupId'] as String,
      date = raw['date'] as String,
      topic = raw['topic'] as String?,
      homework = raw['homework'] as String?,
      change = ClassChange.of(raw),
      updatedBy = raw['updatedBy'] as String?;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final String groupId;

  /// `YYYY-MM-DD` in the tenant time zone.
  final String date;

  /// What was taught.
  final String? topic;

  /// The homework in words.
  final String? homework;

  /// Null when the class is as the timetable says.
  final ClassChange? change;
  final String? updatedBy;

  @override
  Map<String, Enum?> get enumFields => {'plan': change?.plan};
}
