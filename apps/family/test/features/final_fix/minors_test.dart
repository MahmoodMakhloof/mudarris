import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/core/paper_image_loader.dart';
import 'package:mudarris_family/features/exams/graded_paper_viewer.dart';
import 'package:mudarris_family/features/exams/trend_chart.dart';

import '../month/month_harness.dart';
import '../notifications/notifications_harness.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

class _Loader implements PaperImageLoader {
  @override
  Future<Uint8List> load(String url) async => _png;
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('minor: each graded paper image has a spoken label', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(
              child: GradedPaperViewer(
                urls: const ['u0', 'u1'],
                loader: _Loader(),
                onForbidden: () async => const ['u0', 'u1'],
                onRetry: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pump();
    final images = t.widgetList<Image>(find.byType(Image)).toList();
    expect(images.map((i) => i.semanticLabel), [
      examPaperPage(1, 2),
      examPaperPage(2, 2),
    ]);
  });

  test('minor: the trend runs right to left in an RTL layout', () {
    const size = Size(300, 160);
    final ltr = TrendPainter.pointsFor([10, 50, 90], size);
    final rtl = TrendPainter.pointsFor([10, 50, 90], size, rtl: true);
    expect(ltr[0].dx, lessThan(ltr[2].dx));
    // Oldest first: in RTL the oldest point is the right-most.
    expect(rtl[0].dx, greaterThan(rtl[2].dx));
    expect(rtl[0].dy, ltr[0].dy);
  });

  testWidgets('minor: same child on a parent key and a student key at one '
      'teacher: the inbox rows carry a mode pill', (t) async {
    t.view.physicalSize = const Size(800, 6000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(
      () async => bootNotes([
        (
          scope: FamilyScope.parent,
          student: 'عمر',
          tenant: 'أ. سامي',
          bodies: {
            inboxPath: notePage([note('a1', at: '2026-12-10T12:00:00.000Z')]),
          },
        ),
        (
          scope: FamilyScope.student,
          student: 'عمر',
          tenant: 'أ. سامي',
          bodies: {
            inboxPath: notePage([note('b1', at: '2026-12-10T10:00:00.000Z')]),
          },
        ),
      ]),
    );
    await t.pumpWidget(FamilyApp(router: getIt<GoRouter>()));
    getIt<GoRouter>().go('/notifications');
    await settleMonth(t);
    expect(find.text(modeParentLabel), findsOneWidget);
    expect(find.text(modeStudentLabel), findsOneWidget);
  });
}
