import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import '../../core/egypt_defaults.dart';
import '../../core/tenant_clock.dart';
import '../auth/auth_cubit.dart';

/// Whether the signed-in user is the account owner. Checkout, auto-renew and cancel are
/// owner only (the server answers 403 to anyone else); no session or no provider means
/// not owner (fail closed).
bool isOwnerOfContext(BuildContext context) {
  try {
    final claims = claimsOf(context.read<AuthCubit>().state);
    return claims != null && claims.role == 'owner';
  } on Object {
    return false;
  }
}

/// `120` or `بدون حد` for a null (unlimited) cap.
String limitLabelAr(int? limit) => limit == null ? 'من غير حد' : '$limit';

/// `لحد 120 طالب`, `طلاب من غير حد`: what a plan offers, in the website's words.
String studentsOfferAr(int? max) => switch (max) {
  null => 'طلاب من غير حد',
  1 => 'طالب واحد',
  2 => 'طالبين اتنين',
  <= 10 => 'لحد $max طلاب',
  _ => 'لحد $max طالب',
};

/// `مساعد واحد`, `5 مساعدين`, `15 مساعد`.
String assistantsOfferAr(int max) => switch (max) {
  0 => 'من غير مساعدين',
  1 => 'مساعد واحد',
  2 => 'مساعدين اتنين',
  <= 10 => '$max مساعدين',
  _ => '$max مساعد',
};

/// The badge text of a subscription status.
String statusLabelAr(SubStatus s) => switch (s) {
  SubStatus.trial => 'فترة تجريبية',
  SubStatus.active => 'مفعّل',
  SubStatus.pastDue => 'محتاج تجديد',
  SubStatus.suspended => 'متوقف مؤقتًا',
  SubStatus.cancelled => 'ملغي',
  SubStatus.unknown => '—',
};

/// `باقي يوم` / `باقي يومين` / `باقي 5 أيام` (Western digits).
String daysLeftAr(int days) {
  if (days <= 0) return 'آخر يوم النهارده';
  if (days == 1) return 'باقي يوم';
  if (days == 2) return 'باقي يومين';
  if (days <= 10) return 'باقي $days أيام';
  return 'باقي $days يوم';
}

/// Trial line: `آخر يوم في الفترة التجريبية` at 0 days, otherwise `باقي 5 أيام في الفترة التجريبية`.
String trialDaysLeftAr(int days) => days <= 0
    ? 'آخر يوم في الفترة التجريبية'
    : '${daysLeftAr(days)} في الفترة التجريبية';

/// The Arabic name of a limit resource of a plan-limit refusal.
String resourceNameAr(String? resource) => switch (resource) {
  'student' => 'الطلاب',
  'assistant' => 'المساعدين',
  'group' => 'المجموعات',
  _ => 'الباقة',
};

/// `30 نوفمبر 2026`: [d] on the Egyptian calendar, never the device's zone.
String dateLabel(DateTime d, {String zone = EgyptDefaults.timezone}) {
  final l = tenantWallClock(zone, d);
  return '${l.day} ${kMonthsAr[l.month - 1]} ${l.year}';
}

/// The last day before [end]. An end at midnight belongs to the day it closes, not to the next.
DateTime lastMomentOf(DateTime end) =>
    end.subtract(const Duration(milliseconds: 1));

/// Whole days after today before [end] on the tenant's calendar: 0 on the last one.
int daysUntil(
  DateTime end, {
  String zone = EgyptDefaults.timezone,
  DateTime? now,
}) {
  DateTime day(String ymd) {
    final p = ymd.split('-').map(int.parse).toList();
    return DateTime.utc(p[0], p[1], p[2]);
  }

  final n = day(
    tenantToday(zone, now: now),
  ).difference(day(tenantToday(zone, now: lastMomentOf(end))));
  final d = -n.inDays;
  return d < 0 ? 0 : d;
}
