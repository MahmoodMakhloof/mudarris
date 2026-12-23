import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../data/repos/money_repository.dart' show CollectInputError;

/// `1,250.50 ج.م`, western digits.
String egp(Money m) => '${m.display()} ج.م';

const _months = [
  'يناير',
  'فبراير',
  'مارس',
  'أبريل',
  'مايو',
  'يونيو',
  'يوليو',
  'أغسطس',
  'سبتمبر',
  'أكتوبر',
  'نوفمبر',
  'ديسمبر',
];

/// `2026-12` -> `ديسمبر 2026` (the input is returned when it is not a month).
String monthLabelAr(String month) {
  final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(month);
  if (m == null) return month;
  final i = int.parse(m.group(2)!);
  if (i < 1 || i > 12) return month;
  return '${_months[i - 1]} ${m.group(1)}';
}

/// [month] moved by [by] months (`2026-12` + 1 = `2027-01`).
String shiftMonth(String month, int by) {
  final p = month.split('-').map(int.parse).toList();
  final idx = p[0] * 12 + (p[1] - 1) + by;
  final y = idx ~/ 12;
  final mo = idx % 12 + 1;
  return '${y.toString().padLeft(4, '0')}-${mo.toString().padLeft(2, '0')}';
}

String invoiceStatusAr(InvoiceStatus s) => switch (s) {
  InvoiceStatus.pending => 'غير مسدد',
  InvoiceStatus.partial => 'مسدد جزئيًا',
  InvoiceStatus.paid => 'مسدد',
  InvoiceStatus.cancelled => 'ملغاة',
  InvoiceStatus.unknown => 'غير معروف',
};

MdPillTone invoiceStatusTone(InvoiceStatus s) => switch (s) {
  InvoiceStatus.paid => MdPillTone.ok,
  InvoiceStatus.partial => MdPillTone.caution,
  InvoiceStatus.pending => MdPillTone.warn,
  InvoiceStatus.cancelled || InvoiceStatus.unknown => MdPillTone.neutral,
};

/// The four methods a teacher can pick, in display order.
const kCollectMethods = [
  PaymentMethod.cash,
  PaymentMethod.instapay,
  PaymentMethod.wallet,
  PaymentMethod.other,
];

String paymentMethodAr(PaymentMethod m) => switch (m) {
  PaymentMethod.cash => 'كاش',
  PaymentMethod.instapay => 'إنستا باي',
  PaymentMethod.wallet => 'محفظة',
  PaymentMethod.other => 'أخرى',
  PaymentMethod.restore => 'استرجاع',
  PaymentMethod.unknown => 'غير معروف',
};

/// Label of the pending marker on a payment or invoice.
const kPendingPaymentLabel = 'لم تتأكد بعد';

String conflictKindAr(MoneyConflictKind k) => switch (k) {
  MoneyConflictKind.overpayment => 'دفع زيادة',
  MoneyConflictKind.voidedPayment => 'دفعات ملغاة بإعادة فتح',
  MoneyConflictKind.creditOverdrawn => 'رصيد بالسالب',
  MoneyConflictKind.unknown => 'تعارض غير معروف',
};

/// Why the server proposes a different amount.
String adjustmentReasonAr(AdjustmentReason r) => switch (r) {
  AdjustmentReason.studentChanged => 'تغيّرت بيانات الطالب',
  AdjustmentReason.groupChanged => 'تغيّرت المجموعة',
  AdjustmentReason.rulesChanged => 'تغيّرت قواعد الحساب',
  AdjustmentReason.calendarChanged => 'تغيّر تقويم الشهر',
  AdjustmentReason.manual => 'تعديل يدوي',
  AdjustmentReason.unknown => 'سبب غير معروف',
};

/// The Arabic text of a money input error, or a generic line for anything else.
String moneyErrorAr(Object e) => switch (e) {
  CollectInputError(:final message) => message,
  _ => 'تعذّر تنفيذ العملية. حاول مرة أخرى.',
};
