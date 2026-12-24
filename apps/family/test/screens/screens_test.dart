// Every main screen of the family app on a small phone with the real fonts, through the real router over the fake
// API. Fails when a screen throws or overflows. With SCREENS_DIR set it also writes one PNG per screen (the
// `screens` workflow uploads them).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/features/classes/class_words.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../features/exams/exam_fixtures.dart';
import '../features/home/home_fixtures.dart';
import '../features/month/month_harness.dart';
import '../features/notifications/notifications_harness.dart'
    show bootNotes, inboxPath, notePage;
import '../support/screen_shot.dart';

Map<String, Object?> _day(String date, String status, [String? notes]) => {
  'date': date,
  'groupId': 'g1',
  'status': status,
  'notes': ?notes,
};

Map<String, Object?> _invoice(
  String id,
  String month,
  String status,
  String paid,
  String remaining, {
  List<(String, String)> extras = const [],
}) => {
  'id': id,
  'month': month,
  'status': status,
  'mode': 'monthly',
  'sessionCount': null,
  'gross': '300.00',
  'discount': '0.00',
  'adjustmentsTotal': '0.00',
  'extras': [
    for (final (title, amount) in extras) {'title': title, 'amount': amount},
  ],
  'net': '300.00',
  'paid': paid,
  'remaining': remaining,
  'dueOn': '2026-12-31',
  'payBy': '2027-01-05',
  'cancelReason': null,
};

Map<String, Object?> _note(
  String id,
  String kind,
  String title,
  String body, {
  bool seen = true,
}) => {
  'id': id,
  'kind': kind,
  'title': title,
  'body': body,
  'data': <String, Object?>{},
  'createdAt': '2026-12-10T10:00:00.000Z',
  'seen': seen,
};

final _lastClass = classJson(
  '2026-12-08',
  topic: 'المعادلات التربيعية وحلها بالقانون العام',
  homework: 'صفحة 40 من 1 لـ10\nوحل امتحان الباب الأول من كتاب الوزارة',
);

/// Two changes and a homework, as a busy week has them.
Map<String, Object?> _home(FamilyScope scope) {
  final changes = [
    changeJson(
      '2026-12-12',
      'moved',
      newDate: '2026-12-13',
      newTime: '18:00',
      note: 'القاعة مش فاضية يوم السبت',
    ),
    changeJson('2026-12-15', 'cancelled'),
  ];
  return scope == FamilyScope.parent
      ? parentHomeJson(changes: changes, lastClass: _lastClass)
      : studentHomeJson(changes: changes, lastClass: _lastClass);
}

final Map<String, Object?> _bodies = {
  '/family/teacher': {
    ...teacherJson(),
    'contactPhone': '01012345678',
    'bio': 'مدرس رياضيات للمرحلة الثانوية، خبرة 15 سنة.',
    'subjects': ['رياضيات', 'إحصاء'],
    'links': [
      {'platform': 'youtube', 'url': 'https://youtube.com/@sami'},
      {'platform': 'facebook', 'url': 'https://facebook.com/sami'},
    ],
  },
  inboxPath: notePage([
    _note(
      'n1',
      'exam_result',
      'نتيجة امتحان',
      'عمر — اختبار الجبر: 17.00 من 20.00',
      seen: false,
    ),
    _note(
      'n2',
      'attendance_absent',
      'تسجيل غياب',
      'اتسجّل غياب عمر عن حصة أ. سامي يوم الثلاثاء 1 ديسمبر',
    ),
    _note(
      'n3',
      'payment_recorded',
      'الدفعة وصلت',
      'وصلت دفعة 100.00 ج.م من مصاريف ديسمبر 2026 لـعمر. المتبقي 150.00 ج.م.',
    ),
    _note('n4', 'homework', 'الواجب', 'واجب عمر يوم الأربعاء 9 ديسمبر: اتسلّم'),
  ]),
  '/family/notification-preferences': {
    'available': [
      'attendance_present',
      'attendance_absent',
      'homework',
      'homework_set',
      'class_change',
    ],
    'mutedKinds': ['attendance_present'],
  },
  '/family/classes': {
    'month': '2026-12',
    'today': '2026-12-10',
    'days': [
      classJson(
        '2026-12-12',
        change: changeJson(
          '2026-12-12',
          'moved',
          newDate: '2026-12-13',
          newTime: '18:00',
          note: 'القاعة مش فاضية يوم السبت',
        ),
      ),
      _lastClass,
      classJson('2026-12-05', topic: 'الدوال', homework: 'ص 33'),
      classJson('2026-12-01', change: changeJson('2026-12-01', 'cancelled')),
    ],
  },
  '/family/exams/ex-1': examDetail('ex-1'),
  // Marked by hand on paper: a mark and nothing else.
  '/family/exams/ex-2': examDetail('ex-2', answers: const []),
  '/family/attendance': monthJson(
    counts: {'present': 5, 'absent': 1, 'late': 2},
    days: [
      {
        ..._day('2026-12-08', 'present', 'ممتاز'),
        'topic': 'المعادلات التربيعية وحلها بالقانون العام',
      },
      _day('2026-12-05', 'late', 'جاء بعد الحصة بربع ساعة'),
      {
        ..._day('2026-12-01', 'absent'),
        'topic': 'الدوال',
        'homework': 'ص 33 كلها',
      },
    ],
  ),
  '/family/homework': {
    ...monthJson(
      counts: {'done': 4, 'not_done': 1, 'late': 1, 'not_submitted': 2},
      days: [
        {..._day('2026-12-05', 'done'), 'homework': 'ص 33 كلها'},
        {
          ..._day('2026-12-01', 'not_submitted'),
          'homework': 'أسئلة الدرس التاني',
        },
      ],
    ),
    'due': {
      'date': '2026-12-08',
      'homework': 'صفحة 40 من 1 لـ10\nوحل امتحان الباب الأول من كتاب الوزارة',
    },
  },
  '/family/money': {
    'today': '2026-12-10',
    'creditBalance': '50.00',
    'outstandingTotal': '200.00',
    'payTo': {'wallet': '01012345678', 'instapay': 'sami.math@instapay'},
    'invoices': [
      _invoice(
        'i1',
        '2026-12',
        'partial',
        '100.00',
        '200.00',
        extras: [('ملزمة الباب التاني', '60.00')],
      ),
      _invoice('i2', '2026-11', 'paid', '300.00', '0.00'),
    ],
    'payments': [
      {
        'id': 'p1',
        'kind': 'payment',
        'month': '2026-12',
        'amount': '100.00',
        'method': 'instapay',
        'paidOn': '2026-12-03',
      },
    ],
  },
  examsPath: examList(
    [for (var i = 1; i <= 4; i++) examItem(i, percent: 95 - i * 6)],
    trend: [70, 76, 85, 89],
  ),
};

void main() {
  setUpAll(loadBrandFonts);
  setUp(() async {
    phoneClock = () => DateTime(2026, 12, 10, 12);
    await resetDependencies();
  });
  tearDown(() async {
    phoneClock = DateTime.now;
    await resetDependencies();
  });

  final parent = <String, String Function(MonthHarness)>{
    '01-home': (h) => '/child/${h.groupId}',
    '02-attendance': (h) => '/child/${h.groupId}/attendance',
    '03-homework': (h) => '/child/${h.groupId}/homework',
    '04-money': (h) => '/child/${h.groupId}/money',
    '05-teacher': (h) => '/child/${h.groupId}/teacher',
    '06-notifications': (_) => '/notifications',
    '07-settings': (_) => '/settings',
    '08-keys': (_) => '/settings/keys',
    '09-about': (_) => '/settings/about',
    '10-welcome': (_) => '/welcome',
    '11-add-code': (_) => '/add-code',
    '12-prefs': (h) => '/notifications/prefs/${h.entry.entryId}',
    '23-classes': (h) => '/child/${h.groupId}/classes',
  };

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 25; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  Future<void> show(
    WidgetTester t,
    FamilyScope scope,
    String Function(MonthHarness) location,
    String name, {
    List<String> taps = const [],
    AppUpdates? updates,
  }) async {
    usePhone(t);
    final h = await bootMonth(
      t,
      serverScope: scope,
      bodies: {..._bodies, '/family/home': _home(scope)},
    );
    await t.pumpWidget(FamilyApp(router: h.router, updates: updates));
    h.router.go(location(h));
    await settle(t);
    for (final label in taps) {
      await t.tap(find.text(label).last);
      await settle(t);
    }
    await saveScreen(t, name);
    await close(t);
  }

  for (final MapEntry(key: name, value: location) in parent.entries) {
    testWidgets('$name fits a small phone', (t) async {
      await show(t, FamilyScope.parent, location, name);
    });
  }
  testWidgets('17-home-update fits a small phone', (t) async {
    await show(
      t,
      FamilyScope.parent,
      (h) => '/child/${h.groupId}',
      '17-home-update',
      updates: AppUpdates(
        app: 'family',
        build: 0,
        site: Uri.parse('https://mudarris.online'),
      )..offerForTest(const AppUpdate(version: '1.0.1', required: false)),
    );
  });
  testWidgets('the consent page fits a small phone', (t) async {
    usePhone(t);
    final h = await bootMonth(
      t,
      serverScope: FamilyScope.parent,
      bodies: {
        ..._bodies,
        '/family/consent': {
          'consent': {
            'version': 1,
            // The draft that comes with the system (apps/api/migrations/0043_guardian_consent.sql), shortened.
            'text':
                'بصفتي ولي أمر الطالب، أوافق على أن يحتفظ المدرس ببيانات الطالب على منصة مدرِس ويستخدمها لمتابعته '
                'الدراسية فقط، وهي:\n• الاسم والصف والمنطقة ورقم موبايل الطالب ورقم ولي الأمر.\n'
                '• الحضور والواجبات ودرجات الامتحانات.\n• المصروفات والمدفوعات.\n\n'
                'يمكنني في أي وقت أن أطلب مسحها، أو أن أسحب هذه الموافقة.',
            'status': 'none',
            'at': null,
            'source': null,
            'guardianName': null,
          },
        },
      },
    );
    h.router.go('/child/${h.groupId}');
    await t.pumpWidget(FamilyApp(router: h.router));
    await settle(t);
    await saveScreen(t, '18-consent');
    await t.dragFrom(const Offset(180, 500), const Offset(0, -500));
    await settle(t);
    await t.tap(find.byKey(const Key('consentYes')));
    await settle(t);
    await saveScreen(t, '19-consent-missing');
    await close(t);
  });
  testWidgets('20-student-home fits a small phone', (t) async {
    await show(
      t,
      FamilyScope.student,
      (h) => '/child/${h.groupId}',
      '20-student-home',
    );
  });
  testWidgets('21-student-exams fits a small phone', (t) async {
    await show(
      t,
      FamilyScope.student,
      (h) => '/child/${h.groupId}',
      '21-student-exams',
      taps: ['الامتحانات'],
    );
  });
  testWidgets('22-exam-now fits a small phone', (t) async {
    await show(
      t,
      FamilyScope.student,
      (h) => '/child/${h.groupId}',
      '22-exam-now',
      taps: ['امتحان دلوقتي'],
    );
  });
  for (final (name, title) in [
    ('13-exam', 'امتحان 1'),
    ('14-exam-by-hand', 'امتحان 2'),
  ]) {
    testWidgets('$name fits a small phone', (t) async {
      await show(
        t,
        FamilyScope.parent,
        (h) => '/child/${h.groupId}',
        name,
        taps: ['الامتحانات', title],
      );
    });
  }

  testWidgets('a child with two teachers fits a small phone', (t) async {
    usePhone(t);
    late String group;
    await t.runAsync(() async {
      await bootNotes([
        for (final (tenant, accent) in [
          ('أ. سامي', 'blue'),
          ('أ. هالة', 'pink'),
        ])
          (
            scope: FamilyScope.parent,
            student: 'عمر أحمد',
            tenant: tenant,
            bodies: {
              ..._bodies,
              '/family/teacher': {
                ...teacherJson(accent: accent),
                'displayName': tenant,
              },
              '/family/home': parentHomeJson(),
            },
          ),
      ]);
      group = (await getIt<ChildGroups>().groups()).single.groupId;
    });
    final router = getIt<GoRouter>();
    await t.pumpWidget(FamilyApp(router: router));
    router.go('/child/$group');
    await settle(t);
    await saveScreen(t, '15-two-teachers');
    await t.tap(find.text('أ. هالة'));
    await settle(t);
    await saveScreen(t, '16-other-teacher');
    await t.tap(find.byKey(const Key('child-switcher-open')));
    await settle(t);
    await saveScreen(t, '17-switcher');
    await close(t);
  });
}
