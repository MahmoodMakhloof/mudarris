import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';

import '../month/month_harness.dart';
import 'notifications_harness.dart';

typedef _Spec = ({
  FamilyScope scope,
  String student,
  String tenant,
  Map<String, Object?> bodies,
});

_Spec _spec(
  FamilyScope scope,
  String student,
  String tenant,
  List<Map<String, Object?>> items, {
  int? unseen,
  Map<String, Object?> extra = const {},
}) => (
  scope: scope,
  student: student,
  tenant: tenant,
  bodies: {
    inboxPath: notePage(items, unseen: unseen),
    ...extra,
  },
);

Future<NotesBoot> _open(WidgetTester t, List<_Spec> specs) async {
  t.view.physicalSize = const Size(800, 6000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late NotesBoot b;
  await t.runAsync(() async => b = await bootNotes(specs));
  await t.pumpWidget(FamilyApp(router: getIt<GoRouter>()));
  getIt<GoRouter>().go('/notifications');
  await settleMonth(t);
  return b;
}

/// The location on top, query included (a pushed page keeps its own URI).
String _loc() {
  final conf = getIt<GoRouter>().routerDelegate.currentConfiguration;
  final top = conf.last;
  return top is ImperativeRouteMatch
      ? top.matches.uri.toString()
      : conf.uri.toString();
}

Future<void> _tap(WidgetTester t, String title) async {
  await t.tap(find.text(title));
  await settleMonth(t);
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('lists the merged inbox with child and teacher, and marks seen '
      'once per key', (t) async {
    final b = await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ. سامي', [
        note('a2', at: '2026-12-10T12:00:00.000Z', kind: 'exam_result'),
      ]),
      _spec(FamilyScope.student, 'سلمى', 'أ. منى', [
        note('b1', at: '2026-12-10T10:00:00.000Z'),
      ]),
    ]);
    expect(find.text('عنوان a2'), findsOneWidget);
    expect(find.text('عنوان b1'), findsOneWidget);
    expect(find.text('عمر'), findsOneWidget);
    expect(find.text('أ. منى'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('عنوان a2')).dy,
      lessThan(t.getTopLeft(find.text('عنوان b1')).dy),
    );
    expect(b.posts(), hasLength(2));
    expect(b.seenBodies(), unorderedEquals(['a2', 'b1']));
  });

  testWidgets('an empty inbox says so', (t) async {
    await _open(t, [_spec(FamilyScope.parent, 'عمر', 'أ', const [])]);
    expect(find.text(inboxEmpty), findsOneWidget);
  });

  testWidgets('exam_result opens that exam of that key', (t) async {
    final b = await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ', [
        note('a1', kind: 'exam_result', data: {'examId': 'x9'}),
      ]),
    ]);
    await _tap(t, 'عنوان a1');
    expect(_loc(), '/child/${b.entries.single.groupId}/exam/x9');
  });

  testWidgets('P4-10: an unknown kind keeps the inbox and never throws', (
    t,
  ) async {
    await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ', [
        note('a1', kind: 'brand_new_kind', data: {'x': 1}),
      ]),
    ]);
    await _tap(t, 'عنوان a1');
    expect(t.takeException(), isNull);
    expect(_loc(), '/notifications');
    expect(find.text('عنوان a1'), findsOneWidget);
  });

  testWidgets('P4-10: daily_summary opens the child home', (t) async {
    final b = await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ', [
        note('a1', kind: 'daily_summary'),
      ]),
    ]);
    await _tap(t, 'عنوان a1');
    expect(
      _loc(),
      '/child/${b.entries.single.groupId}?entry=${b.entries.single.entryId}',
    );
  });

  testWidgets('payment_recorded opens money for a parent key', (t) async {
    final b = await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ', [
        note('a1', kind: 'payment_recorded'),
      ]),
    ]);
    await _tap(t, 'عنوان a1');
    expect(_loc(), startsWith('/child/${b.entries.single.groupId}/money'));
  });

  testWidgets('payment_recorded is absent from a student key inbox', (t) async {
    final b = await _open(t, [
      _spec(FamilyScope.student, 'سلمى', 'ب', [
        note('b1', kind: 'payment_recorded', at: '2026-12-10T12:00:00.000Z'),
        note('b2', kind: 'homework', at: '2026-12-10T10:00:00.000Z'),
      ]),
    ]);
    expect(find.text('عنوان b1'), findsNothing);
    expect(find.text('عنوان b2'), findsOneWidget);
    expect(b.paths('/family/money'), isEmpty);
  });

  testWidgets('attendance opens that month: the first request carries it', (
    t,
  ) async {
    final b = await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ', [
        note('a1', kind: 'attendance_absent', data: {'date': '2026-11-28'}),
      ]),
    ]);
    await _tap(t, 'عنوان a1');
    expect(_loc(), contains('/attendance?entry='));
    expect(_loc(), contains('month=2026-11'));
    expect(b.paths('/family/attendance'), ['/family/attendance?month=2026-11']);
  });

  testWidgets('homework opens that month on the key it came from', (t) async {
    final b = await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ', const []),
      _spec(FamilyScope.student, 'سلمى', 'ب', [
        note('b1', kind: 'homework', data: {'month': '2026-10'}),
      ]),
    ]);
    await _tap(t, 'عنوان b1');
    expect(_loc(), contains('/homework?entry=${b.entries[1].entryId}'));
    expect(b.paths('/family/homework'), ['/family/homework?month=2026-10']);
  });

  testWidgets('the prefs page of one key toggles and PUTs the whole list', (
    t,
  ) async {
    final b = await _open(t, [
      _spec(FamilyScope.student, 'سلمى', 'ب', [note('b1')]),
    ]);
    await t.tap(find.byKey(const Key('open-prefs')));
    await settleMonth(t);
    expect(_loc(), '/notifications/prefs/${b.entries.single.entryId}');
    expect(find.byType(Switch), findsNWidgets(7));
    expect(find.text(notificationKindLabel('payment_recorded')), findsNothing);
    await t.tap(find.byKey(const Key('pref-homework')));
    await settleMonth(t);
    final put = b.fake.requests.lastWhere((r) => r.method == 'PUT');
    expect(jsonDecode(put.body!), {
      'mutedKinds': ['homework'],
    });
  });

  testWidgets('with two keys the prefs button asks which one (real router)', (
    t,
  ) async {
    final b = await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ', [note('a1')]),
      _spec(FamilyScope.student, 'سلمى', 'ب', [note('b1')]),
    ]);
    await t.tap(find.byKey(const Key('open-prefs')));
    await settleMonth(t);
    expect(find.text(inboxPickKey), findsOneWidget);
    await t.tap(find.byKey(Key('prefs-key-${b.entries[1].entryId}')));
    await settleMonth(t);
    expect(find.text(inboxPickKey), findsNothing);
    expect(_loc(), '/notifications/prefs/${b.entries[1].entryId}');
    expect(find.byType(Switch), findsNWidgets(7));
  });

  testWidgets('the shell bell shows the unseen sum over the keys', (t) async {
    final b = await _open(t, [
      _spec(FamilyScope.parent, 'عمر', 'أ', [note('a1')], unseen: 3),
      _spec(FamilyScope.student, 'سلمى', 'ب', [note('b1')], unseen: 4),
    ]);
    getIt<GoRouter>().go('/child/${b.entries.first.groupId}');
    await settleMonth(t);
    expect(find.byKey(const Key('bell-badge')), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
  });
}
