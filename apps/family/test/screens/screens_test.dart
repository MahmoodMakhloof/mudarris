// Every main screen of the family app on a small phone with the real fonts, through the real router over the fake
// API. Fails when a screen throws or overflows. With SCREENS_DIR set it also writes one PNG per screen (the
// `screens` workflow uploads them).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';

import '../features/exams/exam_fixtures.dart';
import '../features/home/home_fixtures.dart';
import '../features/month/month_harness.dart';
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
  String remaining,
) => {
  'id': id,
  'month': month,
  'status': status,
  'mode': 'monthly',
  'sessionCount': null,
  'gross': '300.00',
  'discount': '0.00',
  'adjustmentsTotal': '0.00',
  'net': '300.00',
  'paid': paid,
  'remaining': remaining,
  'dueOn': '2026-12-31',
  'payBy': '2027-01-05',
  'cancelReason': null,
};

final Map<String, Object?> _bodies = {
  '/family/attendance': monthJson(
    counts: {'present': 5, 'absent': 1, 'late': 2},
    days: [
      _day('2026-12-08', 'present', 'ممتاز'),
      _day('2026-12-05', 'late', 'جاء بعد الحصة بربع ساعة'),
      _day('2026-12-01', 'absent'),
    ],
  ),
  '/family/homework': monthJson(
    counts: {'done': 4, 'not_done': 1, 'late': 1, 'not_submitted': 2},
    days: [
      _day('2026-12-09', 'done'),
      _day('2026-12-02', 'not_submitted'),
    ],
  ),
  '/family/money': {
    'today': '2026-12-10',
    'creditBalance': '50.00',
    'outstandingTotal': '200.00',
    'invoices': [
      _invoice('i1', '2026-12', 'partial', '100.00', '200.00'),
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
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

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
  };

  Future<void> show(
    WidgetTester t,
    FamilyScope scope,
    String Function(MonthHarness) location,
    String name, {
    String? tapTab,
  }) async {
    usePhone(t);
    final h = await bootMonth(t, serverScope: scope, bodies: _bodies);
    await t.pumpWidget(FamilyApp(router: h.router));
    Future<void> settle() async {
      for (var i = 0; i < 25; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    h.router.go(location(h));
    await settle();
    if (tapTab != null) {
      await t.tap(find.text(tapTab).last);
      await settle();
    }
    await saveScreen(t, name);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  for (final MapEntry(key: name, value: location) in parent.entries) {
    testWidgets('$name fits a small phone', (t) async {
      await show(t, FamilyScope.parent, location, name);
    });
  }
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
      tapTab: 'الامتحانات',
    );
  });
}
