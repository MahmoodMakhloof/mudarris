import 'package:mudarris_api/mudarris_api.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/teacher_copy.dart';
import 'money_labels.dart';

/// Opens [uri] outside the app; true when something handled it. Injected so tests
/// (and the family-access tab) never reach the platform.
typedef LinkLauncher = Future<bool> Function(Uri uri);

Future<bool> launchExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// The receipt text: student, month, the amount just collected, what is still
/// owed (when known) and the teacher's title and name.
String receiptText({
  required StudentRow student,
  required String month,
  required Money amount,
  required Money? remaining,
  required TeacherCopy copy,
}) {
  // The balance line is stated only when the balance is known: a null
  // [remaining] (placeholder invoice, failed read) never claims "paid in full".
  final left = remaining == null
      ? null
      : remaining.piastres > 0
      ? 'المتبقي: ${egp(remaining)}'
      : 'تم سداد الشهر بالكامل';
  return 'إيصال استلام\n'
      'الطالب: ${student.name}\n'
      'الشهر: ${monthLabelAr(month)}\n'
      'المبلغ المدفوع: ${egp(amount)}\n'
      '${left == null ? '' : '$left\n'}'
      'مع ${copy.titleWithName}';
}

/// The wa.me link of the receipt: to the parent's number (else the student's),
/// as `20` followed by the number without its leading 0; without any number the
/// contact picker (`https://wa.me/?text=`).
Uri receiptUri({
  required StudentRow student,
  required String month,
  required Money amount,
  required Money? remaining,
  required TeacherCopy copy,
}) {
  final text = receiptText(
    student: student,
    month: month,
    amount: amount,
    remaining: remaining,
    copy: copy,
  );
  final phone =
      canonicalPhone(student.parentPhone) ?? canonicalPhone(student.phone);
  final to = phone == null ? '' : '20${phone.substring(1)}';
  return Uri.parse('https://wa.me/$to?text=${Uri.encodeComponent(text)}');
}

/// Opens WhatsApp with the receipt; false when nothing could open it.
Future<bool> shareReceiptWhatsApp({
  required StudentRow student,
  required String month,
  required Money amount,
  required Money? remaining,
  required TeacherCopy copy,
  LinkLauncher? launch,
}) => (launch ?? launchExternal)(
  receiptUri(
    student: student,
    month: month,
    amount: amount,
    remaining: remaining,
    copy: copy,
  ),
);
