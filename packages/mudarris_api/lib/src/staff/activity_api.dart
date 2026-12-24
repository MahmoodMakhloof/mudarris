import '../http/api_client.dart';

/// Who or what an entry of the log is about.
class ActivitySubject {
  ActivitySubject.fromJson(Map<String, dynamic> json)
    : kind = json['kind'] as String,
      id = json['id'] as String?,
      name = json['name'] as String;

  /// `student`, `group`, `exam` or `staff`; open set.
  final String kind;

  /// Null once it is deleted: named, with nothing to open.
  final String? id;
  final String name;
}

/// One thing a person of this account did (docs/SYNC_PROTOCOL.md "Who did what").
class ActivityEntry {
  ActivityEntry.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      at = json['at'] as String,
      action = json['action'] as String,
      topic = json['topic'] as String,
      actorId = _map(json['actor'])?['id'] as String?,
      actorName = _map(json['actor'])?['name'] as String?,
      about = switch (_map(json['about'])) {
        final a? => ActivitySubject.fromJson(a),
        null => null,
      },
      exam = json['exam'] as String?,
      month = json['month'] as String?,
      amount = json['amount'] as String?,
      from = json['from'] as String?,
      to = json['to'] as String?,
      note = json['note'] as String?,
      detail = json['detail'] as String?,
      termsBefore = _map(_map(json['terms'])?['before']),
      termsAfter = _map(_map(json['terms'])?['after']);

  static Map<String, dynamic>? _map(Object? v) =>
      (v as Map?)?.cast<String, dynamic>();

  final String id;

  /// ISO 8601, UTC.
  final String at;

  /// e.g. `payment.reopened`; open set.
  final String action;

  /// `money`, `students`, `exams` or `settings`; open set.
  final String topic;
  final String? actorId;
  final String? actorName;
  final ActivitySubject? about;

  /// The title of the exam a mark belongs to.
  final String? exam;

  /// `YYYY-MM`.
  final String? month;
  final String? amount;

  /// The value before and after: a sum, a mark, a percentage, a role, a state or an address.
  final String? from;
  final String? to;

  /// Words somebody typed with it.
  final String? note;

  /// An expense's category, a code's scope, a picture's kind, a link's platform.
  final String? detail;

  /// What a student or a group pays; [termsBefore] is null for a new student who starts with a discount.
  final Map<String, dynamic>? termsBefore;
  final Map<String, dynamic>? termsAfter;
}

/// A page of the log, newest first.
class ActivityPage {
  const ActivityPage.of(this.items, this.next);

  ActivityPage.fromJson(Map<String, dynamic> json)
    : items = [
        for (final i in json['items'] as List)
          ActivityEntry.fromJson((i as Map).cast<String, dynamic>()),
      ],
      next = json['next'] as String?;

  final List<ActivityEntry> items;

  /// The `before` of the next page, or null.
  final String? next;
}

/// `GET /activity` (`manage_employees`): who did what in this account.
class ActivityApi {
  ActivityApi(this._api);

  final ApiClient _api;

  /// [actor] is a staff id, [topic] one of `money`, `students`, `exams`, `settings`.
  Future<ActivityPage> list({
    String? before,
    int? limit,
    String? actor,
    String? topic,
  }) async {
    final r = await _api.send(
      'GET',
      '/activity',
      query: {
        'before': ?before,
        'limit': ?limit?.toString(),
        'actor': ?actor,
        'topic': ?topic,
      },
    );
    return ActivityPage.fromJson(r.jsonMap);
  }
}
