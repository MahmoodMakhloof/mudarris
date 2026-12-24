import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/core/months.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../month/month_harness.dart';

const _path = '/family/attendance';

Map<String, Object?> _day(String date, String status, {String? notes}) => {
  'date': date,
  'groupId': 'g1',
  'status': status,
  'notes': ?notes,
};

Map<String, Object?> _december({bool notes = false}) => monthJson(
  counts: {'present': 1, 'absent': 1, 'late': 1},
  days: [
    _day('2026-12-08', 'present', notes: notes ? 'ممتاز' : null),
    _day('2026-12-05', 'late', notes: notes ? 'جاء بعد الحصة' : null),
    _day('2026-12-01', 'absent'),
  ],
);

Color? _dot(WidgetTester t, String date) {
  final c = t.widget<Container>(find.byKey(Key('dot-$date')));
  return (c.decoration as BoxDecoration).color;
}

Future<MonthHarness> _open(
  WidgetTester t, {
  FamilyScope scope = FamilyScope.parent,
  FamilyScope? stored,
  Map<String, Object?> bodies = const {},
}) async {
  t.view.physicalSize = const Size(800, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final h = await bootMonth(
    t,
    serverScope: scope,
    storedScope: stored,
    bodies: {_path: _december(), ...bodies},
  );
  await openTab(t, h, tabAttendance);
  return h;
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('parent: month header, counts and the status dots', (t) async {
    await _open(t);
    expect(find.text('ديسمبر 2026'), findsOneWidget);
    // The first request has no month: the server decides the current one.
    expect(find.text(attendancePresent), findsWidgets);
    final c = MdColors.of(t.element(find.byKey(const Key('dot-2026-12-08'))));
    expect(_dot(t, '2026-12-08'), c.ok);
    expect(_dot(t, '2026-12-05'), c.cautionFill);
    expect(_dot(t, '2026-12-01'), c.warnFill);
  });

  testWidgets(
    'what was taught is under each day, and the homework too for a day missed',
    (t) async {
      Map<String, Object?> written(String date, String status) => {
        ..._day(date, status),
        'topic': 'درس $date',
        'homework': 'واجب $date',
      };
      await _open(
        t,
        bodies: {
          _path: monthJson(
            counts: {'present': 1, 'absent': 1},
            days: [
              written('2026-12-08', 'present'),
              written('2026-12-05', 'absent'),
              _day('2026-12-01', 'present'),
            ],
          ),
        },
      );
      expect(find.text('درس 2026-12-08'), findsOneWidget);
      expect(find.text('واجب 2026-12-08'), findsNothing);
      expect(find.text('درس 2026-12-05'), findsOneWidget);
      expect(find.text('واجب 2026-12-05'), findsOneWidget);
      expect(find.text(classTopic), findsNWidgets(2));
    },
  );

  testWidgets('next is disabled at the server month plus 2, prev walks back', (
    t,
  ) async {
    final h = await _open(
      t,
      bodies: {
        '$_path?month=2027-01': monthJson(month: '2027-01'),
        '$_path?month=2027-02': monthJson(month: '2027-02'),
        '$_path?month=2026-11': monthJson(month: '2026-11'),
      },
    );
    IconButton btn(String k) => t.widget<IconButton>(find.byKey(Key(k)));
    expect(btn('month-next').onPressed, isNotNull);
    await t.tap(find.byKey(const Key('month-next')));
    await settleMonth(t);
    expect(find.text('يناير 2027'), findsOneWidget);
    await t.tap(find.byKey(const Key('month-next')));
    await settleMonth(t);
    expect(find.text('فبراير 2027'), findsOneWidget);
    expect(btn('month-next').onPressed, isNull);
    expect(btn('month-prev').onPressed, isNotNull);
    // Never asked beyond the bound.
    expect(h.paths(_path), isNot(contains('$_path?month=2027-03')));
    await t.tap(find.byKey(const Key('month-prev')));
    await settleMonth(t);
    expect(find.text('يناير 2027'), findsOneWidget);
  });

  testWidgets('prev is disabled at 2020-01', (t) async {
    await _open(
      t,
      bodies: {
        _path: monthJson(today: '2020-02-10'),
        '$_path?month=2020-01': monthJson(
          today: '2020-02-10',
          month: '2020-01',
        ),
      },
    );
    IconButton btn(String k) => t.widget<IconButton>(find.byKey(Key(k)));
    expect(btn('month-prev').onPressed, isNotNull);
    await t.tap(find.byKey(const Key('month-prev')));
    await settleMonth(t);
    expect(find.text('يناير 2020'), findsOneWidget);
    expect(btn('month-prev').onPressed, isNull);
  });

  testWidgets('parent sees teacher notes, only where present', (t) async {
    await _open(t, bodies: {_path: _december(notes: true)});
    expect(find.text('ممتاز'), findsOneWidget);
    expect(find.text('جاء بعد الحصة'), findsOneWidget);
    expect(find.byKey(const Key('note-2026-12-01')), findsNothing);
  });

  testWidgets('student render has no notes even when the body carries them', (
    t,
  ) async {
    await _open(
      t,
      scope: FamilyScope.student,
      bodies: {_path: _december(notes: true)},
    );
    expect(find.text('ديسمبر 2026'), findsOneWidget);
    expect(find.text('ممتاز'), findsNothing);
    expect(find.text('جاء بعد الحصة'), findsNothing);
    expect(find.byKey(const Key('note-2026-12-08')), findsNothing);
  });

  testWidgets('student mode asks for attendance but never for money', (
    t,
  ) async {
    final h = await _open(t, scope: FamilyScope.student);
    expect(h.paths(_path), isNotEmpty);
    expect(h.fake.requests.where((r) => r.path.contains('money')), isEmpty);
  });

  testWidgets('an unknown status renders as Arabic fallback copy, no crash', (
    t,
  ) async {
    await _open(
      t,
      bodies: {
        _path: monthJson(
          counts: {'present': 1},
          days: [_day('2026-12-03', 'excused')],
        ),
      },
    );
    expect(find.text('excused'), findsNothing);
    expect(find.text(genericUnknown), findsOneWidget);
    expect(find.byKey(const Key('dot-2026-12-03')), findsOneWidget);
  });

  testWidgets('P4-15d: a body that does not decode rechecks scope once, keeps '
      'the key and does not loop', (t) async {
    final h = await _open(
      t,
      scope: FamilyScope.student,
      stored: FamilyScope.parent,
      bodies: {
        _path: {'garbage': true},
      },
    );
    // The scope change rebuilds the screen (new scope, new cubit), which may
    // re-check once more: bounded at one per screen instance, never a loop.
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(2));
    final e = (await t.runAsync(
      () => getIt<KeyringStore>().byId(h.entry.entryId),
    ))!;
    expect(e.scope, FamilyScope.student);
    expect(find.text(monthLoadFailed), findsOneWidget);
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
  });

  testWidgets('P4-15d: scope unchanged: one recheck, key kept, retry offered', (
    t,
  ) async {
    final h = await _open(
      t,
      bodies: {
        _path: {'garbage': true},
      },
    );
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    expect(find.text(monthLoadFailed), findsOneWidget);
    expect(find.text(homeRetry), findsOneWidget);
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
  });

  test('month helpers use the server strings only', () {
    expect(shiftMonth('2026-12', 1), '2027-01');
    expect(shiftMonth('2026-01', -1), '2025-12');
    expect(maxMonthFor('2026-12-10'), '2027-02');
    expect(maxMonthFor('2026-11-30'), '2027-01');
    expect(minMonth, '2020-01');
  });

  test('attendance and month files never read the device clock', () {
    for (final dir in [
      'lib/features/attendance',
      'lib/features/homework',
      'lib/features/month',
    ]) {
      for (final f in Directory(dir).listSync(recursive: true)) {
        if (f is File && f.path.endsWith('.dart')) {
          expect(f.readAsStringSync(), isNot(contains('DateTime.now')));
        }
      }
    }
    expect(
      File('lib/core/months.dart').readAsStringSync(),
      isNot(contains('DateTime.now')),
    );
  });
}
