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
      -5: 'الآن',
      0: 'الآن',
      1: 'منذ دقيقة',
      2: 'منذ دقيقتين',
      3: 'منذ 3 دقائق',
      10: 'منذ 10 دقائق',
      11: 'منذ 11 دقيقة',
      59: 'منذ 59 دقيقة',
      60: 'منذ ساعة',
      119: 'منذ ساعة',
      120: 'منذ ساعتين',
      179: 'منذ ساعتين',
      180: 'منذ 3 ساعات',
      600: 'منذ 10 ساعات',
      659: 'منذ 10 ساعات',
      660: 'منذ 11 ساعة',
      1439: 'منذ 23 ساعة',
      1440: 'منذ يوم',
      2879: 'منذ يوم',
      2880: 'منذ يومين',
      4320: 'منذ 3 أيام',
      14400: 'منذ 10 أيام',
      15839: 'منذ 10 أيام',
      15840: 'منذ 11 يومًا',
      144000: 'منذ 100 يومًا',
    };
    table.forEach((minutes, text) {
      expect(StaleBanner.ageText(minutes), text, reason: '$minutes min');
    });
  });

  test('the label prefixes ageText with the last-update caption', () {
    final now = DateTime.utc(2026, 12, 2, 12);
    expect(
      StaleBanner.ageLabel(now.subtract(const Duration(seconds: 59)), now),
      'آخر تحديث: الآن',
    );
    expect(
      StaleBanner.ageLabel(now.subtract(const Duration(hours: 2)), now),
      'آخر تحديث: منذ ساعتين',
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
      expect(find.text('آخر تحديث: منذ 7 دقائق'), findsOneWidget);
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
      expect(find.text('آخر تحديث: منذ 3 دقائق'), findsOneWidget);
      expect(find.text('تعذّر الاتصال بالخادم'), findsOneWidget);
    });

    testWidgets('a future fetchedAt (clock skew) reads as now', (tester) async {
      await tester.pumpWidget(
        _wrap(
          StaleBanner(_now.add(const Duration(minutes: 2)), clock: () => _now),
        ),
      );
      expect(find.text('آخر تحديث: الآن'), findsOneWidget);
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
      expect(find.text('آخر تحديث: منذ دقيقة'), findsOneWidget);
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('آخر تحديث: منذ دقيقتين'), findsOneWidget);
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
