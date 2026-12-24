import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../cash/cash_sums.dart' show expenseLabelAr;
import '../money/billing_calendar_page.dart' show percentLabelAr;
import '../money/money_labels.dart';
import '../staff/staff_presets.dart' show roleLabelAr;

/// The parts of the log, in the order of its filter.
const kActivityTopics = {
  'money': 'الفلوس',
  'students': 'الطلاب',
  'exams': 'الامتحانات',
  'settings': 'الإعدادات',
};

/// What happened, as nouns: they fit whoever did it, and «مين» stands beside them. A drift test holds the keys to the
/// server's list.
const kActivityLabels = {
  'payment.reopened': 'رجوع في دفعة',
  'invoice.cancelled': 'إلغاء فاتورة',
  'invoice.uncancelled': 'رجوع فاتورة ملغية',
  'invoice.adjusted': 'تعديل فاتورة',
  'invoice.extra_added': 'إضافة على الحساب',
  'invoice.extra_removed': 'إلغاء إضافة',
  'adjustment.confirmed': 'موافقة على سعر جديد',
  'adjustment.dismissed': 'رفض سعر جديد',
  'credit.applied': 'دفع من المدفوع مقدم',
  'credit.refunded': 'رجوع فلوس مدفوعة مقدم',
  'money_conflict.resolved': 'مراجعة دفعة عليها خلاف',
  'expense.saved': 'مصروف',
  'expense.deleted': 'حذف مصروف',
  'billing_calendar.changed': 'تغيير حساب شهر',
  'settings.billing_rules_changed': 'تغيير قواعد الفواتير',
  'student.terms_changed': 'تغيير حساب طالب',
  'group.terms_changed': 'تغيير سعر مجموعة',
  'student.deleted': 'حذف طالب',
  'student.erased': 'مسح بيانات طالب نهائيًا',
  'group.deleted': 'حذف مجموعة',
  'pending_registration.converted': 'قبول طلب تسجيل',
  'pending_registration.dismissed': 'رفض طلب تسجيل',
  'access_code.rotated': 'كود دخول جديد',
  'family_device.revoked': 'إلغاء دخول موبايل من العائلة',
  'consent.given': 'تسجيل موافقة ولي الأمر',
  'consent.withdrawn': 'سحب موافقة ولي الأمر',
  'exam.status_changed': 'تغيير حالة امتحان',
  'exam.deleted': 'حذف امتحان',
  'exam.regraded': 'إعادة تصحيح امتحان',
  'exam_result.bonus_set': 'درجات زيادة',
  'staff.created': 'إضافة مساعد',
  'staff.permissions_changed': 'تغيير صلاحيات',
  'staff.disabled': 'إيقاف حساب مساعد',
  'staff.enabled': 'تفعيل حساب مساعد',
  'staff.password_reset': 'كلمة سر جديدة لمساعد',
  'settings.pay_to_changed': 'تغيير أرقام التحويل',
  'settings.slug_changed': 'تغيير رابط الصفحة',
  'settings.media_changed': 'تغيير صور الصفحة',
  'teacher_link.deleted': 'حذف رابط من الصفحة',
  'exam_lan_secret.rotated': 'مفتاح جديد لامتحانات الواي فاي',
  'account.exported': 'تنزيل نسخة من كل البيانات',
  'account.erasure_requested': 'طلب مسح الحساب',
  'account.erasure_withdrawn': 'رجوع في طلب مسح الحساب',
};

/// What undoes, cancels or deletes: marked, so an eye running down the list stops at it.
const _undoing = {
  'payment.reopened',
  'invoice.cancelled',
  'invoice.extra_removed',
  'credit.refunded',
  'expense.deleted',
  'student.deleted',
  'student.erased',
  'group.deleted',
  'exam.deleted',
  'account.erasure_requested',
};

bool undoes(ActivityEntry e) => _undoing.contains(e.action);

MdSection activitySection(String topic) => switch (topic) {
  'money' => MdSection.money,
  'students' => MdSection.people,
  'exams' => MdSection.exam,
  _ => MdSection.info,
};

IconData activityIcon(ActivityEntry e) => switch (e.action) {
  'payment.reopened' || 'credit.refunded' => Icons.undo_rounded,
  'invoice.cancelled' => Icons.block_rounded,
  'student.terms_changed' || 'group.terms_changed' => Icons.sell_outlined,
  'expense.saved' || 'expense.deleted' => Icons.shopping_bag_outlined,
  final a when a.endsWith('.deleted') || a.endsWith('.erased') =>
    Icons.delete_outline_rounded,
  _ => switch (e.topic) {
    'money' => Icons.receipt_long_outlined,
    'students' => Icons.person_outline_rounded,
    'exams' => Icons.quiz_outlined,
    _ => Icons.settings_outlined,
  },
};

/// `200.00` as money; an amount that does not read as one stays as it came.
String _egp(String v) {
  try {
    return egp(Money.parse(v));
  } on FormatException {
    return v;
  }
}

/// The entry's headline: what happened, with the sum or the value it is about.
String activityTitle(ActivityEntry e) {
  final label =
      kActivityLabels[e.action] ??
      'تغيير في ${kActivityTopics[e.topic] ?? 'الحساب'}';
  final amount = e.amount;
  return switch (e.action) {
    'payment.reopened' ||
    'invoice.cancelled' ||
    'credit.applied' ||
    'credit.refunded' when amount != null => '$label: ${_egp(amount)}',
    'invoice.extra_added' when amount != null =>
      'إضافة «${e.note ?? ''}»: ${_egp(amount)}',
    'invoice.extra_removed' when amount != null =>
      'إلغاء «${e.note ?? ''}»: ${_egp(amount)}',
    'expense.saved' || 'expense.deleted' when amount != null =>
      '$label ${expenseLabelAr(ExpenseCategory.decode(e.detail))}: ${_egp(amount)}',
    'exam.status_changed' => switch (e.to) {
      'running' => 'فتح امتحان',
      'finished' => 'قفل امتحان',
      'draft' => 'رجوع امتحان مسودة',
      _ => label,
    },
    'settings.media_changed' => switch ((e.detail, e.to)) {
      ('logo', null) => 'شيل الشعار من الصفحة',
      ('logo', _) => 'تغيير شعار الصفحة',
      ('cover', null) => 'شيل صورة الغلاف',
      ('cover', _) => 'تغيير صورة الغلاف',
      _ => label,
    },
    _ => label,
  };
}

/// What a student pays, in words.
String studentTermsAr(
  Map<String, dynamic> t, {
  Map<String, String> reasons = const {},
}) {
  final value = '${t['discountValue'] ?? ''}';
  final fee = t['customMonthlyFee'] as String?;
  final discount = switch (t['discountType']) {
    'sibling' => 'خصم إخوة',
    'free' => switch (reasons[t['exemptionReason']]) {
      final r? => 'إعفاء ($r)',
      null => 'إعفاء',
    },
    'custom' when t['discountIsPercent'] == true => 'خصم ${_plain(value)}%',
    'custom' => 'خصم ${_egp(value)}',
    _ => null,
  };
  if (fee != null) {
    return [
      'سعر خاص ${_egp(fee)}',
      if (discount != null && t['discountType'] != 'none') discount,
    ].join('، ');
  }
  return discount ?? 'من غير خصم';
}

/// `25.00` -> `25`.
String _plain(String v) => v.replaceFirst(RegExp(r'\.?0+$'), '');

String _groupTermsAr(Map<String, dynamic> t) =>
    t['billingMode'] == 'per_session'
    ? '${_egp('${t['pricePerSession'] ?? '0'}')} في الحصة'
          '${t['chargeAbsence'] == true ? '، والغياب بيتحسب' : ''}'
    : '${_egp('${t['pricePerMonth'] ?? '0'}')} في الشهر';

/// What stands under the headline: who it was about, what it was and became, and the words typed with it.
String activityLine(ActivityEntry e, {Map<String, String> reasons = const {}}) {
  final (before, after) = (e.termsBefore, e.termsAfter);
  String terms(Map<String, dynamic> t) => e.action == 'group.terms_changed'
      ? _groupTermsAr(t)
      : studentTermsAr(t, reasons: reasons);
  final month = e.month;
  final named = month == null || e.action == 'billing_calendar.changed'
      ? null
      : monthLabelAr(month);
  final change = switch ((e.from, e.to)) {
    (final a?, final b?) => (a, b),
    _ => null,
  };
  return [
    ?e.about?.name,
    ?e.exam,
    if (e.topic == 'money' && e.about?.kind == 'student') ?named,
    if (after != null)
      before == null
          ? 'من أول ما اتسجّل: ${terms(after)}'
          : 'كان ${terms(before)}، وبقى ${terms(after)}',
    ...switch (e.action) {
      'invoice.adjusted' || 'adjustment.confirmed' when change != null => [
        'من ${_egp(change.$1)} لـ ${_egp(change.$2)}',
      ],
      'expense.saved' when e.from != null => ['كان ${_egp(e.from!)}'],
      'billing_calendar.changed' when month != null => [
        monthLabelAr(month),
        'كان ${_percent(e.from)}، وبقى ${_percent(e.to)}',
      ],
      'exam_result.bonus_set' when change != null => [
        'من ${_plain(change.$1)} لـ ${_plain(change.$2)}',
      ],
      'staff.created' when e.to != null => [roleLabelAr(e.to!)],
      'staff.permissions_changed' when change != null && e.from != e.to => [
        'من ${roleLabelAr(change.$1)} لـ ${roleLabelAr(change.$2)}',
      ],
      'settings.pay_to_changed' => [
        if (e.from != null) 'كان ${e.from}',
        e.to == null ? 'اتشالت' : 'بقى ${e.to}',
      ],
      'settings.slug_changed' when change != null => [
        'من ${change.$1} لـ ${change.$2}',
      ],
      'access_code.rotated' => [
        e.detail == 'parent' ? 'كود ولي الأمر' : 'كود الطالب',
      ],
      _ => const <String>[],
    },
    if (e.note != null && !e.action.startsWith('invoice.extra_'))
      switch (e.action) {
        'payment.reopened' ||
        'invoice.cancelled' ||
        'invoice.adjusted' => 'السبب: ${e.note}',
        _ => e.note!,
      },
  ].join('، ');
}

/// A month's percent as the calendar page says it.
String _percent(String? v) => percentLabelAr(int.tryParse(v ?? '') ?? 100);
