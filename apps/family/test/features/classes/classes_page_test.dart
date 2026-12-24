import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/features/classes/class_words.dart';

import '../home/home_fixtures.dart';
import '../month/month_harness.dart';

Map<String, Object?> _month(String month, List<Map<String, Object?>> days) => {
  'month': month,
  'today': '2026-12-10',
  'days': days,
};

void main() {
  setUp(() => phoneClock = () => DateTime(2026, 12, 10, 12));
  tearDown(() async {
    phoneClock = DateTime.now;
    await getIt.reset();
  });

  final last = classJson(
    '2026-12-08',
    topic: 'المعادلات التربيعية',
    homework: 'ص 40',
  );
  final december = _month('2026-12', [
    classJson(
      '2026-12-12',
      change: changeJson('2026-12-12', 'cancelled', note: 'القاعة مش فاضية'),
    ),
    classJson('2026-12-08', topic: 'المعادلات التربيعية', homework: 'ص 40'),
  ]);

  Future<MonthHarness> open(WidgetTester t, FamilyScope scope) async {
    final h = await bootMonth(
      t,
      serverScope: scope,
      bodies: {
        '/family/home': scope == FamilyScope.parent
            ? parentHomeJson(
                changes: [changeJson('2026-12-12', 'cancelled')],
                lastClass: last,
              )
            : studentHomeJson(lastClass: last),
        '/family/classes': december,
        '/family/classes?month=2026-11': _month('2026-11', const []),
      },
    );
    await t.pumpWidget(FamilyApp(router: h.router));
    h.router.go('/child/${h.groupId}');
    await settleMonth(t);
    return h;
  }

  testWidgets('a parent: what is off, the next class, the homework, then the '
      'month of them', (t) async {
    final h = await open(t, FamilyScope.parent);
    expect(find.text('حصة السبت 12 ديسمبر اتلغت'), findsOneWidget);
    expect(find.text('الحصة الجاية: الثلاثاء 15 ديسمبر'), findsOneWidget);
    expect(find.text('ص 40'), findsOneWidget);
    expect(find.text('الواجب من حصة الثلاثاء 8 ديسمبر'), findsOneWidget);

    await t.ensureVisible(find.byKey(const Key('all-classes')));
    await t.pump();
    await t.tap(find.byKey(const Key('all-classes')));
    await settleMonth(t);
    expect(find.text(classesTitle), findsOneWidget);
    expect(find.byKey(const Key('class-2026-12-08')), findsOneWidget);
    expect(
      find.text('حصة السبت 12 ديسمبر اتلغت\nالقاعة مش فاضية'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const Key('month-prev')));
    await settleMonth(t);
    expect(h.paths('/family/classes?month=2026-11'), isNotEmpty);
    expect(find.text(classesEmpty), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a student sees the same, with no changes to say', (t) async {
    await open(t, FamilyScope.student);
    expect(find.text('الحصة الجاية: السبت 12 ديسمبر'), findsOneWidget);
    expect(find.text('4:00 م، 90 دقيقة، سنتر النور'), findsOneWidget);
    expect(find.text('ص 40'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a notification opens its month with its key', (t) async {
    final h = await open(t, FamilyScope.student);
    h.router.go(
      '/child/${h.groupId}/classes?entry=${h.entry.entryId}&month=2026-11',
    );
    await settleMonth(t);
    expect(find.text('نوفمبر 2026'), findsOneWidget);
    expect(find.text(classesEmpty), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
