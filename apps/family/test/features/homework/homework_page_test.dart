import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../month/month_harness.dart';

const _path = '/family/homework';

Map<String, Object?> _day(String date, String status, {String? notes}) => {
  'date': date,
  'groupId': 'g1',
  'status': status,
  'notes': ?notes,
};

Map<String, Object?> _december({bool notes = false}) => monthJson(
  counts: {'done': 1, 'not_done': 1, 'late': 1, 'not_submitted': 1},
  days: [
    _day('2026-12-08', 'done', notes: notes ? 'حل كامل' : null),
    _day('2026-12-06', 'not_done'),
    _day('2026-12-04', 'late', notes: notes ? 'سلّم متأخر' : null),
    _day('2026-12-02', 'not_submitted'),
  ],
);

Color? _dot(WidgetTester t, String date) {
  final c = t.widget<Container>(
    find.descendant(
      of: find.byKey(Key('dot-$date')),
      matching: find.byType(Container),
    ),
  );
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
  await openTab(t, h, tabHomework);
  return h;
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('parent: four statuses with token colours', (t) async {
    await _open(t);
    expect(find.text('ديسمبر 2026'), findsOneWidget);
    for (final l in [
      homeworkDone,
      homeworkNotDone,
      homeworkLate,
      homeworkNotSubmitted,
    ]) {
      expect(find.text(l), findsWidgets);
    }
    final c = MdColors.of(t.element(find.byKey(const Key('dot-2026-12-08'))));
    expect(_dot(t, '2026-12-08'), c.ok);
    expect(_dot(t, '2026-12-06'), c.warn);
    expect(_dot(t, '2026-12-04'), c.primaryText);
    expect(_dot(t, '2026-12-02'), c.textMuted);
  });

  testWidgets('next is disabled at the server month plus 2', (t) async {
    await _open(
      t,
      bodies: {
        '$_path?month=2027-01': monthJson(month: '2027-01'),
        '$_path?month=2027-02': monthJson(month: '2027-02'),
      },
    );
    IconButton btn(String k) => t.widget<IconButton>(find.byKey(Key(k)));
    await t.tap(find.byKey(const Key('month-next')));
    await settleMonth(t);
    await t.tap(find.byKey(const Key('month-next')));
    await settleMonth(t);
    expect(find.text('فبراير 2027'), findsOneWidget);
    expect(btn('month-next').onPressed, isNull);
  });

  testWidgets('notes: parent only, and only where present', (t) async {
    await _open(t, bodies: {_path: _december(notes: true)});
    expect(find.text('حل كامل'), findsOneWidget);
    expect(find.byKey(const Key('note-2026-12-06')), findsNothing);
  });

  testWidgets('student render has no notes even when the body carries them', (
    t,
  ) async {
    final h = await _open(
      t,
      scope: FamilyScope.student,
      bodies: {_path: _december(notes: true)},
    );
    expect(find.text('ديسمبر 2026'), findsOneWidget);
    expect(find.text('حل كامل'), findsNothing);
    expect(find.text('سلّم متأخر'), findsNothing);
    expect(h.paths(_path), isNotEmpty);
    expect(h.fake.requests.where((r) => r.path.contains('money')), isEmpty);
  });

  testWidgets('an unknown status renders as Arabic fallback copy, no crash', (
    t,
  ) async {
    await _open(
      t,
      bodies: {
        _path: monthJson(days: [_day('2026-12-03', 'excused')]),
      },
    );
    expect(find.text('excused'), findsNothing);
    expect(find.text(genericUnknown), findsOneWidget);
  });

  testWidgets(
    'P4-15d: undecodable body rechecks once, keeps the key, no loop',
    (t) async {
      final h = await _open(
        t,
        scope: FamilyScope.student,
        stored: FamilyScope.parent,
        bodies: {
          _path: {'garbage': true},
        },
      );
      expect(
        h.fake.requests.where((r) => r.path == '/family/me'),
        hasLength(2),
      );
      final e = (await t.runAsync(
        () => getIt<KeyringStore>().byId(h.entry.entryId),
      ))!;
      expect(e.scope, FamilyScope.student);
      expect(find.text(monthLoadFailed), findsOneWidget);
      expect(
        (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
        hasLength(1),
      );
    },
  );
}
