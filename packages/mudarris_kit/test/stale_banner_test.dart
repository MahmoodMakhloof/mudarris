import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

Widget _wrap(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? MdTheme.light(),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: child),
  ),
);

final _now = DateTime.utc(2026, 12, 2, 10, 30);

void main() {
  group('StaleBanner', () {
    testWidgets('shows the minutes since the last fetch', (tester) async {
      await tester.pumpWidget(
        _wrap(
          StaleBanner(
            _now.subtract(const Duration(minutes: 7, seconds: 40)),
            clock: () => _now,
          ),
        ),
      );
      expect(find.text('آخر تحديث: منذ 7 دقيقة'), findsOneWidget);
    });

    testWidgets('shows the error line under the age', (tester) async {
      await tester.pumpWidget(
        _wrap(
          StaleBanner(
            _now.subtract(const Duration(minutes: 3)),
            error: 'تعذّر الاتصال بالخادم',
            clock: () => _now,
          ),
        ),
      );
      expect(find.text('آخر تحديث: منذ 3 دقيقة'), findsOneWidget);
      expect(find.text('تعذّر الاتصال بالخادم'), findsOneWidget);
    });

    testWidgets('a future fetchedAt (clock skew) reads as 0 minutes', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          StaleBanner(_now.add(const Duration(minutes: 2)), clock: () => _now),
        ),
      );
      expect(find.text('آخر تحديث: منذ 0 دقيقة'), findsOneWidget);
    });

    testWidgets('without fetchedAt only the error is shown', (tester) async {
      await tester.pumpWidget(
        _wrap(const StaleBanner(null, error: 'لا يوجد اتصال')),
      );
      expect(find.textContaining('آخر تحديث'), findsNothing);
      expect(find.text('لا يوجد اتصال'), findsOneWidget);
    });

    testWidgets('with neither it renders nothing', (tester) async {
      await tester.pumpWidget(_wrap(const StaleBanner(null)));
      expect(
        tester.getSize(find.byType(StaleBanner)),
        Size(tester.getSize(find.byType(StaleBanner)).width, 0),
      );
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('the age ticks forward every minute', (tester) async {
      var now = _now;
      await tester.pumpWidget(
        _wrap(
          StaleBanner(
            _now.subtract(const Duration(minutes: 1)),
            clock: () => now,
          ),
        ),
      );
      expect(find.text('آخر تحديث: منذ 1 دقيقة'), findsOneWidget);
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('آخر تحديث: منذ 2 دقيقة'), findsOneWidget);
    });

    testWidgets('the error uses the warn colours', (tester) async {
      await tester.pumpWidget(
        _wrap(const StaleBanner(null, error: 'خطأ'), theme: MdTheme.dark()),
      );
      final c = MdColors.of(tester.element(find.byType(StaleBanner)));
      final text = tester.widget<Text>(find.text('خطأ'));
      expect(text.style!.color, c.warn);
    });
  });
}
