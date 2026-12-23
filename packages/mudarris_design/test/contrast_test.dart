import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';

double _ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
}

void main() {
  for (final (mode, set) in [('light', mdLight), ('dark', mdDark)]) {
    final c = MdColors.fromSet(set);
    for (final a in MdAccent.values) {
      test('$mode ${a.name}: reads on its fill, its tint and the surface', () {
        expect(_ratio(a.on, a.color), greaterThanOrEqualTo(4.5));
        expect(
          _ratio(c.ink(a.color), c.tint(a.color)),
          greaterThanOrEqualTo(4.5),
        );
        expect(_ratio(c.ink(a.color), c.surface), greaterThanOrEqualTo(4.5));
      });
    }
    test('$mode: every section reads on its tint', () {
      for (final s in MdSection.values) {
        final (ink, soft) = c.section(s);
        expect(_ratio(ink, soft), greaterThanOrEqualTo(4.5), reason: s.name);
      }
    });
  }
}
