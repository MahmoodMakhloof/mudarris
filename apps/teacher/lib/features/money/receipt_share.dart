import 'package:mudarris_api/mudarris_api.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/teacher_copy.dart';
import '../whatsapp/template_vars.dart';
import 'class_account.dart';
import 'money_labels.dart';

/// Opens [uri] outside the app; true when something handled it. Injected so tests
/// (and the family-access tab) never reach the platform.
typedef LinkLauncher = Future<bool> Function(Uri uri);

Future<bool> launchExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// The receipt text: student, month, the amount just collected, what is still
/// owed (when known) and the teacher's title and name. For who pays by the class
/// it says how many classes he has paid ([account], this payment in it) in place of the month.
String receiptText({
  required StudentRow student,
  required String month,
  required Money amount,
  required Money? remaining,
  required TeacherCopy copy,
  ClassAccount? account,
}) {
  final owed = account == null ? remaining : account.owed;
  // The balance line is stated only when the balance is known: a null
  // [remaining] (placeholder invoice, failed read) never claims "paid in full".
  final left = owed == null
      ? null
      : owed.piastres > 0
      ? 'المتبقي: ${egp(owed)}'
      : account == null
      ? 'تم سداد الشهر بالكامل'
      : account.left == 0
      ? 'كل اللي عليه مدفوع'
      : 'مدفوع له ${account.ahead}';
  return 'إيصال استلام\n'
      'الطالب: ${student.name}\n'
      '${account == null ? 'الشهر: ${monthLabelAr(month)}\n' : ''}'
      'المبلغ المدفوع: ${egp(amount)}\n'
      '${left == null ? '' : '$left\n'}'
      'مع ${copy.titleWithName}';
}

/// The wa.me link of the receipt, to the guardian's number only (the receipt states
/// money paid and owed: a parent-addressed text, never rerouted to the student).
/// Null without a valid guardian number: there is no contact-picker fallback.
Uri? receiptUri({
  required StudentRow student,
  required String month,
  required Money amount,
  required Money? remaining,
  required TeacherCopy copy,
  ClassAccount? account,
}) {
  final text = receiptText(
    student: student,
    month: month,
    amount: amount,
    remaining: remaining,
    copy: copy,
    account: account,
  );
  return whatsAppUri(whatsAppRecipient(student, parentAddressed: true), text);
}

/// Opens WhatsApp with the receipt; false when there is no valid guardian number or
/// nothing could open it.
Future<bool> shareReceiptWhatsApp({
  required StudentRow student,
  required String month,
  required Money amount,
  required Money? remaining,
  required TeacherCopy copy,
  ClassAccount? account,
  LinkLauncher? launch,
}) async {
  final uri = receiptUri(
    student: student,
    month: month,
    amount: amount,
    remaining: remaining,
    copy: copy,
    account: account,
  );
  if (uri == null) return false;
  return (launch ?? launchExternal)(uri);
}
