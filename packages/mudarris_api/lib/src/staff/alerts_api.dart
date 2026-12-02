import '../http/api_client.dart';

/// One staff alert (docs/NOTIFICATIONS.md `GET /alerts`).
class StaffAlert {
  StaffAlert.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      kind = json['kind'] as String,
      title = json['title'] as String,
      body = json['body'] as String,
      data = (json['data'] as Map? ?? const {}).cast<String, dynamic>(),
      createdAt = json['createdAt'] as String,
      seen = json['seen'] as bool;

  final String id;

  /// e.g. `pending_registration`; open set.
  final String kind;
  final String title;
  final String body;
  final Map<String, dynamic> data;
  final String createdAt;
  final bool seen;
}

/// A page of alerts, newest first.
class AlertsPage {
  AlertsPage.fromJson(Map<String, dynamic> json)
    : items = [
        for (final i in json['items'] as List)
          StaffAlert.fromJson((i as Map).cast<String, dynamic>()),
      ],
      unseen = json['unseen'] as int,
      next = json['next'] as String?;

  final List<StaffAlert> items;
  final int unseen;

  /// The `before` of the next page, or null.
  final String? next;
}

/// `/alerts` (any staff; kinds filtered by permission).
class AlertsApi {
  AlertsApi(this._api);

  final ApiClient _api;

  /// [limit] 1..50 (server default 30); [before] is an alert id from this list.
  Future<AlertsPage> list({String? before, int? limit}) async {
    if (limit != null && (limit < 1 || limit > 50)) {
      throw ArgumentError.value(limit, 'limit', 'must be 1..50');
    }
    final r = await _api.send(
      'GET',
      '/alerts',
      query: {'before': ?before, if (limit != null) 'limit': '$limit'},
    );
    return AlertsPage.fromJson(r.jsonMap);
  }

  /// Marks every alert up to and including [upTo] as seen (`204`).
  Future<void> seen(String upTo) async {
    await _api.send('POST', '/alerts/seen', json: {'upTo': upTo});
  }
}
