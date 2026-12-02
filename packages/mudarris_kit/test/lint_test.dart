// Source guards mirrored from mudarris_design (rulings P0-DIGITS, P0-LS and
// the RTL rule) plus the Phase 3 colour rule (tokens only).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Arabic-Indic digits U+0660–U+0669, Persian digits U+06F0–U+06F9, the
/// Arabic percent sign U+066A and the check marks U+2713/U+2714.
final _digits = RegExp('[\u0660-\u0669\u06F0-\u06F9\u066A\u2713\u2714]');

final _rtl = RegExp(
  r'EdgeInsets\.only\(\s*(left|right)'
  r'|EdgeInsets\.fromLTRB'
  r'|Alignment\.(centerLeft|centerRight|topLeft|topRight|bottomLeft|bottomRight)'
  r'|TextAlign\.(left|right)'
  r'|Positioned\(\s*(left|right)',
);

/// Any letterSpacing other than a literal 0.
final _spacing = RegExp(r'letterSpacing:(?!\s*0(\.0)?\s*[,)])');

/// Raw colours: tokens only (`Colors.transparent` is the one allowed member).
final _colour = RegExp(r'Color\(0x|\bColors\.(?!transparent\b)');

List<File> _dart(List<String> dirs) => [
  for (final dir in dirs)
    ...Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart')),
];

List<String> _hits(List<File> files, RegExp re) => [
  for (final f in files)
    for (final (i, line) in f.readAsLinesSync().indexed)
      if (re.hasMatch(line)) '${f.path}:${i + 1}: ${line.trim()}',
];

void main() {
  test('lib/ and test/ use Western digits and no check-mark glyph', () {
    final files = _dart(['lib', 'test']);
    expect(files.length, greaterThan(8));
    expect(_hits(files, _digits), isEmpty);
  });

  test('lib/ uses only directional (RTL-safe) layout APIs', () {
    expect(_hits(_dart(['lib']), _rtl), isEmpty);
  });

  test('lib/ never sets a non-zero letterSpacing (P0-LS)', () {
    expect(_hits(_dart(['lib']), _spacing), isEmpty);
  });

  test('lib/ uses design tokens, not raw colours', () {
    expect(_hits(_dart(['lib']), _colour), isEmpty);
  });

  test('the patterns catch what they should', () {
    for (final bad in ['\u0668\u0662\u066A', '\u06F3', 'paid \u2713']) {
      expect(_digits.hasMatch(bad), isTrue, reason: bad);
    }
    expect(_digits.hasMatch('82% 10,600 4:00 \u066B \u060C'), isFalse);
    for (final bad in [
      'EdgeInsets.only(left: 4)',
      'EdgeInsets.fromLTRB(1, 2, 3, 4)',
      'Alignment.centerRight',
      'TextAlign.left',
    ]) {
      expect(_rtl.hasMatch(bad), isTrue, reason: bad);
    }
    expect(_rtl.hasMatch('EdgeInsetsDirectional.only(start: 4)'), isFalse);
    expect(_spacing.hasMatch('letterSpacing: 0.5,'), isTrue);
    expect(_spacing.hasMatch('letterSpacing: 0,'), isFalse);
    expect(_spacing.hasMatch('letterSpacing: 0)'), isFalse);
    expect(_colour.hasMatch('Color(0xFF000000)'), isTrue);
    expect(_colour.hasMatch('Colors.red'), isTrue);
    expect(_colour.hasMatch('Colors.transparent'), isFalse);
    expect(_colour.hasMatch('MdColors.of(context)'), isFalse);
  });
}
