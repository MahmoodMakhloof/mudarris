import 'family_json.dart';
import 'notifications.dart';

/// `GET|PUT /family/notification-preferences`.
class NotificationPrefs {
  NotificationPrefs.fromJson(Map<String, dynamic> j)
    : mutedKinds = _kinds(j['mutedKinds']),
      available = _kinds(j['available']);

  static List<FamilyNotificationKind> _kinds(Object? v) => [
    for (final x in stringList(v))
      decodeEnum(
        FamilyNotificationKind.values,
        x,
        FamilyNotificationKind.unknown,
      ),
  ];

  final List<FamilyNotificationKind> mutedKinds;
  final List<FamilyNotificationKind> available;
}
