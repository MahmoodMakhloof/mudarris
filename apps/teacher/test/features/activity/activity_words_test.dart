import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/activity/activity_words.dart';

ActivityEntry entry(String action, [Map<String, Object?> more = const {}]) =>
    ActivityEntry.fromJson({
      'id': 'e',
      'at': '2026-12-20T17:30:00.000Z',
      'action': action,
      'topic': 'money',
      'actor': {'id': 'a', 'name': 'منى'},
      'about': {'kind': 'student', 'id': 's', 'name': 'أحمد سمير'},
      ...more,
    });

(String, String) words(
  String action, [
  Map<String, Object?> more = const {},
  Map<String, String> reasons = const {},
]) {
  final e = entry(action, more);
  return (activityTitle(e), activityLine(e, reasons: reasons));
}

void main() {
  test('every action the server sends has words here, and no other', () {
    final source = File(
      '../api/src/activity/activity.service.ts',
    ).readAsStringSync();
    final list = source.substring(
      source.indexOf('export const ACTIVITY:'),
      source.indexOf('const listQuery'),
    );
    final sent = {
      for (final m in RegExp(
        r"^  '([a-z_.]+)': '([a-z]+)',$",
        multiLine: true,
      ).allMatches(list))
        m[1]!: m[2]!,
    };
    expect(sent, isNotEmpty);
    expect(kActivityLabels.keys.toSet(), sent.keys.toSet());
    expect(kActivityTopics.keys.toSet(), sent.values.toSet());
  });

  test('a payment undone, an invoice changed by hand, a booklet', () {
    expect(
      words('payment.reopened', {
        'month': '2026-12',
        'amount': '200.00',
        'note': 'المبلغ غلط',
      }),
      ('رجوع في دفعة: 200 ج.م', 'أحمد سمير، ديسمبر 2026، السبب: المبلغ غلط'),
    );
    expect(
      words('invoice.adjusted', {
        'month': '2026-12',
        'from': '250.00',
        'to': '200.50',
        'note': 'أخوه معانا',
      }),
      (
        'تعديل فاتورة',
        'أحمد سمير، ديسمبر 2026، من 250 ج.م لـ 200.50 ج.م، السبب: أخوه معانا',
      ),
    );
    expect(
      words('invoice.extra_added', {
        'month': '2026-12',
        'amount': '60.00',
        'note': 'ملزمة الباب الأول',
      }),
      ('إضافة «ملزمة الباب الأول»: 60 ج.م', 'أحمد سمير، ديسمبر 2026'),
    );
  });

  test('what a student pays: what it was and what it became', () {
    const none = {
      'discountType': 'none',
      'discountValue': '0.00',
      'discountIsPercent': true,
    };
    String line(Object? before, Object after, [Map<String, String>? r]) =>
        words('student.terms_changed', {
          'terms': {'before': before, 'after': after},
        }, r ?? const {}).$2;
    expect(
      line(none, {
        'discountType': 'custom',
        'discountValue': '25.00',
        'discountIsPercent': true,
      }),
      'أحمد سمير، كان من غير خصم، وبقى خصم 25%',
    );
    expect(
      line(none, {
        'discountType': 'custom',
        'discountValue': '12.50',
        'discountIsPercent': true,
      }),
      endsWith('وبقى خصم 12.5%'),
    );
    expect(
      line(
        null,
        {'discountType': 'free', 'exemptionReason': 'r1'},
        const {'r1': 'يتيم'},
      ),
      'أحمد سمير، من أول ما اتسجّل: إعفاء (يتيم)',
    );
    expect(
      line(none, {
        'discountType': 'none',
        'discountValue': '0.00',
        'customMonthlyFee': '400.00',
      }),
      endsWith('وبقى سعر خاص 400 ج.م'),
    );
    expect(
      words('group.terms_changed', {
        'about': {'kind': 'group', 'id': 'g', 'name': 'تالتة ثانوي'},
        'terms': {
          'before': {
            'billingMode': 'monthly',
            'pricePerMonth': '250.00',
            'pricePerSession': '0.00',
          },
          'after': {
            'billingMode': 'per_session',
            'pricePerMonth': '250.00',
            'pricePerSession': '40.00',
          },
        },
      }),
      (
        'تغيير سعر مجموعة',
        'تالتة ثانوي، كان 250 ج.م في الشهر، وبقى 40 ج.م في الحصة',
      ),
    );
    expect(
      words('group.terms_changed', {
        'about': {'kind': 'group', 'id': 'g', 'name': 'تالتة ثانوي'},
        'terms': {
          for (final (side, charged) in const [
            ('before', false),
            ('after', true),
          ])
            side: {
              'billingMode': 'per_session',
              'pricePerMonth': '0.00',
              'pricePerSession': '50.00',
              'chargeAbsence': charged,
            },
        },
      }).$2,
      'تالتة ثانوي، كان 50 ج.م في الحصة، وبقى 50 ج.م في الحصة، والغياب بيتحسب',
    );
  });

  test('expenses, months, exams, assistants and the page', () {
    expect(
      words('expense.saved', {
        'about': null,
        'month': '2026-12',
        'amount': '950.00',
        'from': '900.00',
        'detail': 'rent',
        'note': 'القاعة',
      }),
      ('مصروف إيجار: 950 ج.م', 'كان 900 ج.م، القاعة'),
    );
    expect(
      words('billing_calendar.changed', {
        'about': null,
        'month': '2027-01',
        'from': '100',
        'to': '50',
      }),
      ('تغيير حساب شهر', 'يناير 2027، كان كامل، وبقى نص'),
    );
    const exam = {'kind': 'exam', 'id': 'x', 'name': 'امتحان الشهر'};
    expect(
      words('exam.status_changed', {
        'topic': 'exams',
        'about': exam,
        'from': 'running',
        'to': 'finished',
      }),
      ('قفل امتحان', 'امتحان الشهر'),
    );
    expect(
      words('exam_result.bonus_set', {
        'topic': 'exams',
        'exam': 'امتحان الشهر',
        'from': '0.00',
        'to': '2.50',
      }),
      ('درجات زيادة', 'أحمد سمير، امتحان الشهر، من 0 لـ 2.5'),
    );
    const helper = {'kind': 'staff', 'id': 'h', 'name': 'كريم'};
    expect(
      words('staff.created', {
        'topic': 'settings',
        'about': helper,
        'to': 'assistant',
      }),
      ('إضافة مساعد', 'كريم، مساعد'),
    );
    // Only the ticks changed: the role is not said twice.
    expect(
      words('staff.permissions_changed', {
        'topic': 'settings',
        'about': helper,
        'from': 'assistant',
        'to': 'assistant',
      }),
      ('تغيير صلاحيات', 'كريم'),
    );
    expect(
      words('settings.media_changed', {
        'topic': 'settings',
        'about': null,
        'detail': 'logo',
        'to': null,
      }),
      ('شيل الشعار من الصفحة', ''),
    );
    String payTo(String? from, String? to) => words('settings.pay_to_changed', {
      'topic': 'settings',
      'about': null,
      'from': from,
      'to': to,
    }).$2;
    expect(payTo(null, '01012345678'), 'بقى 01012345678');
    expect(
      payTo('01012345678', '01112345678'),
      'كان 01012345678، بقى 01112345678',
    );
    expect(payTo('01012345678', null), 'كان 01012345678، اتشالت');
  });

  test('an action of a newer server still says what part it is about', () {
    expect(words('invoice.something_new').$1, 'تغيير في الفلوس');
    expect(words('x.y', {'topic': 'new'}).$1, 'تغيير في الحساب');
  });
}
