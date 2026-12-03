import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/features/exams/trend_chart.dart';

void main() {
  test(
    'points run left to right, oldest first; 100 on top, 0 at the bottom',
    () {
      const size = Size(300, 160);
      final p = TrendPainter.pointsFor([0, 50, 100], size);
      expect(p[0].dx, lessThan(p[1].dx));
      expect(p[1].dx, lessThan(p[2].dx));
      expect(p[0].dy, greaterThan(p[1].dy));
      expect(p[1].dy, greaterThan(p[2].dy));
    },
  );

  test('out-of-range percents are clamped, one point is centred', () {
    const size = Size(300, 160);
    final p = TrendPainter.pointsFor([150, -5], size);
    expect(p[0].dy, lessThan(p[1].dy));
    final one = TrendPainter.pointsFor([70], size);
    expect(one.single.dx, closeTo((36 + 300 - 10) / 2, 0.01));
  });

  test(
    'exam files use tokens only: no raw colours, no Colors.* but transparent',
    () {
      for (final f in Directory('lib/features/exams').listSync()) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final s = f.readAsStringSync();
        expect(s.contains('Color(0x'), isFalse, reason: f.path);
        expect(
          RegExp(r'\bColors\.(?!transparent\b)').hasMatch(s),
          isFalse,
          reason: f.path,
        );
        expect(s.contains('DateTime.now'), isFalse, reason: f.path);
        expect(s.contains('ج.م'), isFalse, reason: f.path);
      }
    },
  );
}
