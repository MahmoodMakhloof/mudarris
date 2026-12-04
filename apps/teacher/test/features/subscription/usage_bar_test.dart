import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/subscription/usage_bar.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/pump_app.dart';

void main() {
  group('usageTone', () {
    test('amber from 80%, red at 100%', () {
      expect(usageTone(96, 120), UsageTone.amber);
      expect(usageTone(95, 120), UsageTone.normal, reason: '79.2%');
      expect(usageTone(96, 120), UsageTone.amber, reason: 'exactly 80%');
      expect(usageTone(119, 120), UsageTone.amber);
      expect(usageTone(120, 120), UsageTone.red);
      expect(usageTone(130, 120), UsageTone.red);
    });

    test('unlimited is always normal', () {
      expect(usageTone(10, null), UsageTone.normal);
      expect(usageTone(100000, null), UsageTone.normal);
    });

    test('a zero limit does not divide by zero', () {
      expect(() => usageTone(0, 0), returnsNormally);
      expect(usageTone(0, 0), UsageTone.red);
    });
  });

  group('UsageBar', () {
    Future<void> pump(WidgetTester tester, int used, int? limit) =>
        tester.pumpWidget(
          wrapApp(
            FakeAuthCubit(readyAs('owner')),
            UsageBar(label: 'الطلاب', used: used, limit: limit),
          ),
        );

    testWidgets('shows x / limit and the tone of the fill', (tester) async {
      await pump(tester, 96, 120);
      expect(find.text('96 / 120'), findsOneWidget);
      expect(find.byKey(const Key('usageFill:amber')), findsOneWidget);
      await pump(tester, 120, 120);
      expect(find.byKey(const Key('usageFill:red')), findsOneWidget);
      await pump(tester, 10, 120);
      expect(find.byKey(const Key('usageFill:normal')), findsOneWidget);
    });

    testWidgets('unlimited shows the count and a bar that never fills', (
      tester,
    ) async {
      await pump(tester, 700, null);
      expect(find.text('700 · بدون حد'), findsOneWidget);
      final fill = tester.widget<FractionallySizedBox>(
        find.byKey(const Key('usageFill:normal')),
      );
      expect(fill.widthFactor, 0);
    });

    testWidgets('over the limit clamps the bar to full', (tester) async {
      await pump(tester, 150, 120);
      final fill = tester.widget<FractionallySizedBox>(
        find.byKey(const Key('usageFill:red')),
      );
      expect(fill.widthFactor, 1);
    });
  });
}
