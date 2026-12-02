// Global Constraints "Design": only mudarris_design / mudarris_kit tokens.
// Ruling P3-3: raw colours are `Color(0x` and `\bColors.` (so `PdfColors.` is
// fine); `Colors.transparent` is the one allowed member. lib/platform/ is
// exempt. The same design guard fails on physical-direction layout APIs (RTL),
// non-zero letterSpacing (P0-LS) and Arabic-Indic digits (P0-DIGITS).
import 'package:flutter_test/flutter_test.dart';

import 'scan.dart';

final _colour = RegExp(r'Color\(0x|\bColors\.(?!transparent\b)');

final _rtl = RegExp(
  r'EdgeInsets\.only\(\s*(left|right)'
  r'|EdgeInsets\.fromLTRB'
  r'|Alignment\.(centerLeft|centerRight|topLeft|topRight|bottomLeft|bottomRight)'
  r'|TextAlign\.(left|right)'
  r'|Positioned\(\s*(left|right)',
);

final _spacing = RegExp(r'letterSpacing:(?!\s*0(\.0)?\s*[,)])');

/// Arabic-Indic digits, Persian digits, the Arabic percent sign, check marks.
final _digits = RegExp('[٠-٩۰-۹٪✓✔]');

void main() {
  final dart = walk(
    dirs: ['lib'],
    where: (p) => p.endsWith('.dart') && !p.startsWith('lib/platform/'),
  );

  test('lib/ Dart sources are scanned', () {
    final paths = dart.map((f) => f.path.replaceAll(r'\', '/')).toSet();
    expect(paths, containsAll(['lib/main.dart', 'lib/app/app.dart', 'lib/app/env.dart']));
  });

  test('lib/ uses design tokens, not raw colours', () {
    expect(hits(dart, _colour), isEmpty);
  });

  test('lib/ uses only directional (RTL-safe) layout APIs', () {
    expect(hits(dart, _rtl), isEmpty);
  });

  test('lib/ never sets a non-zero letterSpacing (P0-LS)', () {
    expect(hits(dart, _spacing), isEmpty);
  });

  test('lib/ Dart and ARB use Western digits (P0-DIGITS)', () {
    final arb = walk(dirs: ['lib'], where: (p) => p.endsWith('.arb'));
    expect(arb, isNotEmpty);
    expect(hits([...dart, ...arb], _digits), isEmpty);
  });

  test('the patterns catch what they should', () {
    expect(_colour.hasMatch('Color(0xFF0A0A0B)'), isTrue);
    expect(_colour.hasMatch('Colors.red'), isTrue);
    expect(_colour.hasMatch('color: Colors.white,'), isTrue);
    expect(_colour.hasMatch('Colors.transparent'), isFalse);
    expect(_colour.hasMatch('PdfColors.black'), isFalse);
    expect(_colour.hasMatch('MdColors.of(context)'), isFalse);
    for (final bad in [
      'EdgeInsets.only(left: 4)',
      'EdgeInsets.fromLTRB(1, 2, 3, 4)',
      'Alignment.centerRight',
      'TextAlign.left',
      'Positioned( right: 0',
    ]) {
      expect(_rtl.hasMatch(bad), isTrue, reason: bad);
    }
    expect(_rtl.hasMatch('EdgeInsetsDirectional.only(start: 4)'), isFalse);
    expect(_spacing.hasMatch('letterSpacing: 0.5,'), isTrue);
    expect(_spacing.hasMatch('letterSpacing: 0,'), isFalse);
    expect(_digits.hasMatch('٢٥٠'), isTrue);
    expect(_digits.hasMatch('۳'), isTrue);
    expect(_digits.hasMatch('250.50 ٫ ،'), isFalse);
  });
}
