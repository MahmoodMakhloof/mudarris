import 'feed_enums.dart';
import 'feed_json.dart';

/// A `teacher_links` feed row (any staff); one per platform.
class TeacherLinkRow extends FeedRow {
  TeacherLinkRow.fromJson(this.raw)
    : id = raw['id'] as String,
      platform = LinkPlatform.decode(raw['platform']),
      url = raw['url'] as String,
      sortOrder = raw['sortOrder'] as int;

  @override
  final Map<String, dynamic> raw;
  @override
  final String id;
  final LinkPlatform platform;
  final String url;
  final int sortOrder;

  @override
  Map<String, Enum?> get enumFields => {'platform': platform};
}
