import 'package:mudarris_api/mudarris_api.dart';

/// What the staff alerts bell and page need (online only: alerts live on the
/// server, nothing is cached or queued); widget tests fake it.
abstract interface class AlertsAccess {
  /// One page, newest first; [before] is the `next` of the previous page. The
  /// page carries `unseen`, the count the bell shows.
  Future<AlertsPage> list({String? before});

  /// Marks every alert up to and including [upTo] as seen.
  Future<void> seen(String upTo);
}

/// [AlertsAccess] over `GET /alerts` and `POST /alerts/seen`.
class AlertsRepository implements AlertsAccess {
  AlertsRepository(this._api);

  final AlertsApi _api;

  @override
  Future<AlertsPage> list({String? before}) => _api.list(before: before);

  @override
  Future<void> seen(String upTo) => _api.seen(upTo);
}
