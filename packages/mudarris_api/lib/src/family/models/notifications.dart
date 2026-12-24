import 'family_json.dart';

enum FamilyNotificationKind implements WireEnum {
  attendancePresent('attendance_present'),
  attendanceAbsent('attendance_absent'),
  homework('homework'),
  homeworkSet('homework_set'),
  classChange('class_change'),
  paymentRecorded('payment_recorded'),
  invoiceExtra('invoice_extra'),
  feesDue('fees_due'),
  examResult('exam_result'),
  dailySummary('daily_summary'),
  unknown('');

  const FamilyNotificationKind(this.wire);
  @override
  final String wire;

  /// Money is a parent's alone: a key that is not a parent's never shows, lists or mutes one.
  bool get isMoney =>
      this == paymentRecorded || this == invoiceExtra || this == feesDue;

  /// The same for a kind as a push carries it.
  static bool isMoneyWire(Object? wire) =>
      values.any((k) => k.isMoney && k.wire == wire);
}

class FamilyNotification {
  FamilyNotification.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      kind = decodeEnum(
        FamilyNotificationKind.values,
        j['kind'],
        FamilyNotificationKind.unknown,
      ),
      kindRaw = j['kind'] as String? ?? '',
      title = j['title'] as String,
      body = j['body'] as String,
      data = {
        for (final e in (j['data'] as Map? ?? const {}).entries)
          if (e.value != null) e.key as String: e.value.toString(),
      },
      createdAt = j['createdAt'] as String,
      seen = j['seen'] as bool? ?? false;
  final String id;
  final FamilyNotificationKind kind;
  final String kindRaw;
  final String title;
  final String body;

  /// Deep-link ids (`studentId`, `groupId`, `date`, `month`, `invoiceId`, `examId`,
  /// `resultId`, `score`, `total`); every key optional.
  final Map<String, String> data;
  final String createdAt;
  final bool seen;
}

/// `GET /family/notifications`.
class NotificationPage {
  NotificationPage.fromJson(Map<String, dynamic> j)
    : items = mapList(j['items'], FamilyNotification.fromJson),
      unseen = (j['unseen'] as num).toInt(),
      next = j['next'] as String?;
  final List<FamilyNotification> items;
  final int unseen;

  /// Pass as `before` for the following page; `null` on the last page.
  final String? next;
}
