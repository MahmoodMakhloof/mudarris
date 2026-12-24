// The pictures of the family app on mudarris.online: the real screens over made-up data. See the teacher app's
// site_shots_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/features/classes/class_words.dart'
    show phoneClock;

import '../features/home/home_fixtures.dart';
import '../features/month/month_harness.dart';
import '../support/screen_shot.dart';

/// As the server sends it: `#255FCF`.
String _hex(MdAccent a) =>
    '#${(a.color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

void main() {
  setUpAll(loadBrandFonts);
  setUp(() async {
    // The evening of the day the data below is of, so the next class is always the same one.
    phoneClock = () => DateTime(2026, 12, 22, 21);
    await resetDependencies();
  });
  tearDown(() async {
    phoneClock = DateTime.now;
    await resetDependencies();
  });

  /// The evening after a class: marks, homework and money of a student who does well.
  Future<void> shoot(
    WidgetTester t,
    String name, {
    required MdAccent accent,
    required String teacherName,
    required String topic,
  }) async {
    usePhone(t);
    final teacher = {
      ...teacherJson(),
      'displayName': teacherName,
      'branding': {'accentColor': _hex(accent), 'logoUrl': null},
    };
    final home = parentHomeJson(
      today: '2026-12-22',
      lastClass: classJson(
        '2026-12-22',
        topic: topic,
        homework: 'صفحة 112، من 1 لـ8',
      ),
    );
    home['teacher'] = teacher;
    (home['student']! as Map)['name'] = 'يوسف أحمد';
    ((home['student']! as Map)['group'] as Map)
      ..['name'] = 'تالتة ثانوي، السبت والتلات'
      ..['schedule'] = [
        for (final day in ['saturday', 'tuesday'])
          {
            'day': day,
            'time': '16:00',
            'durationMinutes': 90,
            'location': 'سنتر النور',
          },
      ];
    home['attendance'] = {
      'counts': {'present': 6, 'absent': 1, 'late': 0},
      'lastDays': [
        for (final (d, s) in [
          ('01', 'present'),
          ('05', 'present'),
          ('08', 'absent'),
          ('12', 'present'),
          ('15', 'present'),
          ('19', 'present'),
          ('22', 'present'),
        ])
          {'date': '2026-12-$d', 'status': s},
      ],
    };
    home['homework'] = {
      'counts': {'done': 5, 'not_submitted': 1},
      'lastDays': [
        for (final (d, s) in [
          ('01', 'done'),
          ('05', 'done'),
          ('08', 'not_submitted'),
          ('12', 'done'),
          ('15', 'done'),
          ('19', 'done'),
        ])
          {'date': '2026-12-$d', 'status': s},
      ],
    };
    (home['latestExam']! as Map)
      ..['title'] = 'امتحان الشهر'
      ..['examDate'] = '2026-12-19'
      ..['score'] = '18.00'
      ..['percent'] = 90;
    final money = home['money']! as Map
      ..['outstandingTotal'] = '0.00'
      ..['creditBalance'] = '0.00';
    (money['currentInvoice'] as Map)
      ..['status'] = 'paid'
      ..['net'] = '450.00'
      ..['gross'] = '450.00'
      ..['paid'] = '450.00'
      ..['remaining'] = '0.00';
    (money['lastPayment'] as Map?)?['amount'] = '450.00';
    final h = await bootMonth(
      t,
      serverScope: FamilyScope.parent,
      studentName: 'يوسف أحمد',
      tenantName: teacherName,
      bodies: {'/family/teacher': teacher, '/family/home': home},
    );
    await t.pumpWidget(FamilyApp(router: h.router));
    h.router.go('/child/${h.groupId}');
    for (var i = 0; i < 25; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
    await saveScreen(t, name);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  testWidgets(
    'pictures for the site',
    (t) => shoot(
      t,
      'family-home',
      accent: MdAccent.blue,
      teacherName: 'أ. أحمد',
      topic: 'الحث الكهرومغناطيسي',
    ),
  );

  // For the teachers' own pages (public/app/family/<accent>.webp, the top 900 of 600 wide): the app in the teacher's colour,
  // and nothing in it of any one teacher or subject.
  for (final accent in MdAccent.values) {
    testWidgets(
      "a teacher's page, ${accent.name}",
      (t) => shoot(
        t,
        'family-page-${accent.name}',
        accent: accent,
        teacherName: 'اسم المدرس',
        topic: 'الوحدة التانية، الدرس الأول',
      ),
    );
  }
}
