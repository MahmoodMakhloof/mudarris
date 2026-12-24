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
  test('ageText: Arabic number agreement at every boundary', () {
    const table = {
      -5: 'دلوقتي',
      0: 'دلوقتي',
      1: 'من دقيقة',
      2: 'من دقيقتين',
      3: 'من 3 دقايق',
      10: 'من 10 دقايق',
      11: 'من 11 دقيقة',
      59: 'من 59 دقيقة',
      60: 'من ساعة',
      119: 'من ساعة',
      120: 'من ساعتين',
      179: 'من ساعتين',
      180: 'من 3 ساعات',
      600: 'من 10 ساعات',
      659: 'من 10 ساعات',
      660: 'من 11 ساعة',
      1439: 'من 23 ساعة',
      1440: 'من يوم',
      2879: 'من يوم',
      2880: 'من يومين',
      4320: 'من 3 أيام',
      14400: 'من 10 أيام',
      15839: 'من 10 أيام',
      15840: 'من 11 يوم',
      144000: 'من 100 يوم',
    };
    table.forEach((minutes, text) {
      expect(StaleBanner.ageText(minutes), text, reason: '$minutes min');
    });
  });

  test('the label prefixes ageText with the last-update caption', () {
    final now = DateTime.utc(2026, 12, 2, 12);
    expect(
      StaleBanner.ageLabel(now.subtract(const Duration(seconds: 59)), now),
      'آخر تحديث: دلوقتي',
    );
    expect(
      StaleBanner.ageLabel(now.subtract(const Duration(hours: 2)), now),
      'آخر تحديث: من ساعتين',
    );
  });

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
      expect(find.text('آخر تحديث: من 7 دقايق'), findsOneWidget);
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
      expect(find.text('آخر تحديث: من 3 دقايق'), findsOneWidget);
      expect(find.text('تعذّر الاتصال بالخادم'), findsOneWidget);
    });

    testWidgets('a future fetchedAt (clock skew) reads as now', (tester) async {
      await tester.pumpWidget(
        _wrap(
          StaleBanner(_now.add(const Duration(minutes: 2)), clock: () => _now),
        ),
      );
      expect(find.text('آخر تحديث: دلوقتي'), findsOneWidget);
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
      expect(find.text('آخر تحديث: من دقيقة'), findsOneWidget);
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('آخر تحديث: من دقيقتين'), findsOneWidget);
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
