// Ruling P0-DIGITS: numbers use Western (Latin) digits everywhere, matching
// the notifications copy and the HTML screens. The check mark is an icon, not
// the check-mark glyph (it renders like an Arabic seven in Arabic fonts).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Arabic-Indic digits U+0660–U+0669, extended (Persian) digits U+06F0–U+06F9,
/// the Arabic percent sign U+066A and the check marks U+2713/U+2714.
final _forbidden = RegExp('[\u0660-\u0669\u06F0-\u06F9\u066A\u2713\u2714]');

void main() {
  test('lib/ and test/ use Western digits and no check-mark glyph', () {
    final files = [
      for (final dir in ['lib', 'test'])
        ...Directory(dir)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')),
    ];
    expect(files.length, greaterThan(5));

    final hits = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (_forbidden.hasMatch(lines[i])) {
          hits.add('${f.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }
    expect(hits, isEmpty);
  });

  test('the pattern catches Arabic-Indic digits and the check glyph', () {
    for (final bad in ['\u0668\u0662\u066A', '\u0663\u0667', 'paid \u2713']) {
      expect(_forbidden.hasMatch(bad), isTrue, reason: bad);
    }
    expect(_forbidden.hasMatch('82% 10,600 4:00'), isFalse);
  });
}
