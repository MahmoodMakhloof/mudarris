// Global Constraints "No Badawy copy": lib/ and assets/ contain none of these
// strings, case-insensitively. Ruling P3-2: `المستر` is allowed only in
// lib/core/honorific.dart (the honorific table lives there).
import 'package:flutter_test/flutter_test.dart';

import 'scan.dart';

const _honorific = 'lib/core/honorific.dart';

final _patterns = <String, RegExp>{
  for (final p in ['badawy', 'بدوي', '01124409013', 'ahmed-badawy', 'المستر', 'com.mr.'])
    p: RegExp(RegExp.escape(p), caseSensitive: false),
};

void main() {
  final files = walk(dirs: ['lib', 'assets']);

  test('lib/ and assets/ are scanned', () {
    final paths = files.map((f) => f.path.replaceAll(r'\', '/')).toSet();
    expect(paths, containsAll(['lib/app/app.dart', 'lib/l10n/app_ar.arb']));
  });

  for (final MapEntry(key: name, value: re) in _patterns.entries) {
    test('no "$name" in lib/ or assets/', () {
      final allow = name == 'المستر' ? {_honorific} : const <String>{};
      expect(hits(files, re, allow: allow), isEmpty);
    });
  }

  test('المستر is exempt for the honorific file only', () {
    final re = _patterns['المستر']!;
    final hit = hits(files, re).map((h) => h.split(':').first).toSet();
    // The table really lives there, and nowhere else.
    expect(hit, {_honorific});
    expect(hits(files, re, allow: {_honorific}), isEmpty);
    expect(hits(files, re, allow: {'lib/app/app.dart'}), isNotEmpty);
  });

  test('the patterns are case-insensitive and literal', () {
    expect(_patterns['badawy']!.hasMatch('AhmedBadawyLogo'), isTrue);
    expect(_patterns['ahmed-badawy']!.hasMatch('www.Ahmed-Badawy.online'), isTrue);
    expect(_patterns['com.mr.']!.hasMatch('package com.mr.badawy'), isTrue);
    expect(_patterns['com.mr.']!.hasMatch('comXmrX'), isFalse);
    expect(_patterns['المستر']!.hasMatch('مع المستر أحمد'), isTrue);
  });
}
