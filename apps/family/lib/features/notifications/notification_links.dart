import 'package:mudarris_api/mudarris_api.dart';

import '../../core/months.dart';
import '../../data/keyring_store.dart';
import '../exams/exam_detail_page.dart' show ExamDetailArgs;

/// Where a notification leads: a go_router [location] and the optional
/// [extra] it needs.
class NotificationLink {
  const NotificationLink(this.location, [this.extra]);
  final String location;
  final Object? extra;
}

/// The inbox itself: the answer to a kind this app does not know (P4-10).
const inboxLocation = '/notifications';

final _month = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

/// The month a notification is about: `data.date`'s month, else `data.month`;
/// malformed or before 2020-01 means none (the tab opens on its own month).
String? _monthOf(Map<String, String> data, String? serverMonth) {
  final max = serverMonth == null ? null : maxMonthFor(serverMonth);
  final date = data['date'];
  for (final m in [
    if (date != null && date.length >= 7) date.substring(0, 7),
    ?data['month'],
  ]) {
    if (_month.hasMatch(m) &&
        m.compareTo(minMonth) >= 0 &&
        (max == null || m.compareTo(max) <= 0)) {
      return m;
    }
  }
  return null;
}

/// The deep link for [n] opened with [entry]'s key (P4-10 included):
///
/// | kind | opens |
/// |---|---|
/// | `exam_result` | the exam detail (`data.examId`), else the child home |
/// | `payment_recorded` / `invoice_extra` / `fees_due` | money for a parent key; a student key goes home |
/// | `attendance_*` / `homework` | that tab at the month of `data.date` / `data.month` |
/// | `homework_set` / `class_change` | the classes at the month of `data.date` |
/// | `daily_summary` | the child home |
/// | anything else | the inbox |
///
/// Never throws: a missing or malformed payload degrades to the child home or
/// the tab's current month. A month outside 2020-01 .. server month + 2 is
/// dropped. [recheck] is handed to the exam detail.
NotificationLink notificationLink(
  FamilyNotification n,
  KeyEntry entry, {
  Future<bool> Function(String entryId)? recheck,
  String? serverMonth,
}) {
  // Server time only (never the device clock): the notification's own stamp
  // bounds the month like the calendars do (month plus 2).
  final bound =
      serverMonth ??
      (n.createdAt.length >= 7 && _month.hasMatch(n.createdAt.substring(0, 7))
          ? n.createdAt.substring(0, 7)
          : null);
  final gid = entry.groupId;
  if (gid == null || gid.isEmpty) return const NotificationLink(inboxLocation);
  final e = Uri.encodeQueryComponent(entry.entryId);
  final base = '/child/${Uri.encodeComponent(gid)}';
  final home = NotificationLink('$base?entry=$e');

  String tab(String name) {
    final m = _monthOf(n.data, bound);
    return '$base/$name?entry=$e${m == null ? '' : '&month=$m'}';
  }

  switch (n.kind) {
    case FamilyNotificationKind.examResult:
      final id = n.data['examId'];
      if (id == null || id.isEmpty) return home;
      return NotificationLink(
        '$base/exam/${Uri.encodeComponent(id)}',
        recheck == null ? null : ExamDetailArgs(entry.entryId, recheck),
      );
    case FamilyNotificationKind.paymentRecorded:
    case FamilyNotificationKind.invoiceExtra:
    case FamilyNotificationKind.feesDue:
      // Money is for a parent key only; a student key never reaches it.
      return entry.scope == FamilyScope.parent
          ? NotificationLink('$base/money?entry=$e')
          : home;
    case FamilyNotificationKind.attendancePresent:
    case FamilyNotificationKind.attendanceAbsent:
      return NotificationLink(tab('attendance'));
    case FamilyNotificationKind.homework:
      return NotificationLink(tab('homework'));
    case FamilyNotificationKind.homeworkSet:
    case FamilyNotificationKind.classChange:
      return NotificationLink(tab('classes'));
    case FamilyNotificationKind.dailySummary:
      return home;
    case FamilyNotificationKind.unknown:
      return const NotificationLink(inboxLocation);
  }
}
