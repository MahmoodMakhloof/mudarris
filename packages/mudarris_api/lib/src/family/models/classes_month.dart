import '../../classes/classes_on.dart';
import 'family_json.dart';

/// What the teacher wrote about one class: `home.lastClass`, and a day of `GET /family/classes`.
class ClassNote {
  ClassNote.fromJson(Map<String, dynamic> j)
    : date = j['date'] as String,
      topic = j['topic'] as String?,
      homework = j['homework'] as String?,
      change = j['change'] == null
          ? null
          : ClassChange.fromJson(jsonMap(j['change']));

  final String date;

  /// What was taught.
  final String? topic;

  /// The homework in words.
  final String? homework;
  final ClassChange? change;
}

/// `GET /family/classes`: only the days with something to say, newest first.
class ClassesMonth {
  ClassesMonth.fromJson(Map<String, dynamic> j)
    : month = j['month'] as String,
      today = j['today'] as String,
      days = mapList(j['days'], ClassNote.fromJson);

  final String month;
  final String today;
  final List<ClassNote> days;
}
