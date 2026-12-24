import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/exams/trend_chart.dart';

import '../month/month_harness.dart';
import 'exam_fixtures.dart';

Future<MonthHarness> _open(
  WidgetTester t, {
  FamilyScope scope = FamilyScope.parent,
  Map<String, Object?>? bodies,
  void Function(MonthHarness h)? before,
}) async {
  t.view.physicalSize = const Size(800, 6000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final h = await bootMonth(
    t,
    serverScope: scope,
    bodies:
        bodies ??
        {
          pageKey(): examList([examItem(1)], trend: [60, 85]),
        },
  );
  before?.call(h);
  await openTab(t, h, tabExams);
  return h;
}

String? _before(String path) => Uri.parse(path).queryParameters['before'];

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('first request is limit=20 with no cursor; rows render', (
    t,
  ) async {
    final h = await _open(t);
    expect(h.paths(examsPath), [
      '$examsPath?limit=20',
    ], reason: 'first page has no before');
    expect(find.text('امتحان 1'), findsOneWidget);
    expect(find.text('17/20'), findsOneWidget);
    expect(find.text('85%'), findsNWidgets(2), reason: 'the chart and the row');
  });

  testWidgets('23 items with limit 20 keeps paging; before is the last '
      "item's submittedAt verbatim (P4-15c); 7 items stop", (t) async {
    const lastTs = '2026-10-05T09:15:30.007Z';
    final page1 = [
      for (var i = 1; i <= 22; i++) examItem(i),
      examItem(23, submittedAt: lastTs),
    ];
    final page2 = [for (var i = 30; i < 37; i++) examItem(i)];
    final h = await _open(
      t,
      bodies: {
        pageKey(): examList(page1, trend: [50, 70]),
        pageKey(before: lastTs): examList(page2),
      },
    );
    expect(find.text('امتحان 23'), findsOneWidget);
    expect(find.text(examsLoadMore), findsOneWidget);

    await t.tap(find.text(examsLoadMore));
    await settleMonth(t);

    final reqs = h.paths(examsPath).toList();
    expect(reqs, hasLength(2));
    expect(_before(reqs.last), lastTs, reason: 'passed unchanged, Z and ms');
    expect(find.text('امتحان 36'), findsOneWidget);
    expect(find.text('امتحان 23'), findsOneWidget, reason: 'page 1 kept');
    expect(find.text(examsLoadMore), findsNothing, reason: '7 < 20: the end');
  });

  testWidgets('exactly 20 continues, an empty page stops', (t) async {
    final page1 = [for (var i = 1; i <= 20; i++) examItem(i)];
    final lastTs = page1.last['submittedAt']! as String;
    final h = await _open(
      t,
      bodies: {
        pageKey(): examList(page1),
        pageKey(before: lastTs): examList(const []),
      },
    );
    expect(find.text(examsLoadMore), findsOneWidget);
    await t.tap(find.text(examsLoadMore));
    await settleMonth(t);
    expect(h.paths(examsPath), hasLength(2));
    expect(find.text(examsLoadMore), findsNothing);
  });

  testWidgets('a short first page never offers more', (t) async {
    await _open(
      t,
      bodies: {
        pageKey(): examList([for (var i = 1; i <= 19; i++) examItem(i)]),
      },
    );
    expect(find.text(examsLoadMore), findsNothing);
  });

  testWidgets('essay_pending with a null score renders قيد التصحيح', (t) async {
    await _open(
      t,
      bodies: {
        pageKey(): examList([
          examItem(
            1,
            status: 'essay_pending',
            score: null,
            total: null,
            percent: null,
          ),
        ]),
      },
    );
    expect(find.text(examPending), findsOneWidget);
    expect(find.text('null'), findsNothing);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('trend chart is drawn from trend[] oldest first', (t) async {
    await _open(
      t,
      bodies: {
        pageKey(): examList([examItem(1)], trend: [40, 60, 90]),
      },
    );
    final chart = t.widget<TrendChart>(find.byType(TrendChart));
    expect([for (final p in chart.points) p.percent], [40, 60, 90]);
    expect(find.byKey(const Key('trend-paint')), findsOneWidget);
  });

  testWidgets('the chart names the newest exam, says how it stands to the one '
      'before, and dates both ends', (t) async {
    await _open(
      t,
      bodies: {
        pageKey(): examList([examItem(1)], trend: [40, 84.25, 89.5]),
      },
    );
    String text(String key) => t.widget<Text>(find.byKey(Key(key))).data!;
    expect(text('trend-title'), '$examsTrendNewest: اختبار 3');
    expect(text('trend-percent'), '89.5%');
    expect(text('trend-change'), examsTrendUp('5.3'));
    // The older day stands on the left and the newer on the right, like the line above them.
    expect(text('trend-first'), '1 نوفمبر');
    expect(text('trend-last'), '15 نوفمبر');
    expect(
      t.getCenter(find.byKey(const Key('trend-first'))).dx,
      lessThan(t.getCenter(find.byKey(const Key('trend-last'))).dx),
    );
  });

  testWidgets('touching the chart names the exam under the finger', (t) async {
    await _open(
      t,
      bodies: {
        pageKey(): examList([examItem(1)], trend: [70, 50, 50]),
      },
    );
    String text(String key) => t.widget<Text>(find.byKey(Key(key))).data!;
    expect(text('trend-change'), examsTrendSame);
    final box = t.getRect(find.byKey(const Key('trend-paint')));
    await t.tapAt(box.center);
    await t.pump();
    expect(text('trend-title'), 'اختبار 2');
    expect(text('trend-percent'), '50%');
    expect(text('trend-change'), examsTrendDown('20'));
    await t.tapAt(Offset(box.left + 40, box.center.dy));
    await t.pump();
    expect(text('trend-title'), 'اختبار 1');
    // Nothing before the first one.
    expect(find.byKey(const Key('trend-change')), findsNothing);
    expect(find.text('1 نوفمبر'), findsNWidgets(2));
  });

  testWidgets('empty list shows the empty state, no chart', (t) async {
    await _open(t, bodies: {pageKey(): examList(const [])});
    expect(find.text(examsEmpty), findsOneWidget);
    expect(find.byType(TrendChart), findsNothing);
  });

  testWidgets('student mode shows exams too, and never asks for money', (
    t,
  ) async {
    final h = await _open(t, scope: FamilyScope.student);
    expect(find.text('امتحان 1'), findsOneWidget);
    expect(h.paths('/family/money'), isEmpty);
  });

  testWidgets('P4-403: a 403 on a later page rechecks once too', (t) async {
    final page1 = [for (var i = 1; i <= 20; i++) examItem(i)];
    final h = await _open(t, bodies: {pageKey(): examList(page1)});
    h.fake.force(examsPath, 403);
    await t.tap(find.text(examsLoadMore));
    await settleMonth(t);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
    expect(find.text(examsLoadMoreFailed), findsOneWidget);
  });

  testWidgets('P4-403: a 403 on exams rechecks once, keeps the key, no loop', (
    t,
  ) async {
    final h = await _open(t, before: (h) => h.fake.force(examsPath, 403));
    await settleMonth(t);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
    expect(find.text(homeRetry), findsOneWidget);
  });
}
