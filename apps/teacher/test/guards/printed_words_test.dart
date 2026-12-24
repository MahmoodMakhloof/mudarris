import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'scan.dart';

/// The PDF library joins Arabic letters by itself and gets names wrong: «هادي» and «ثانوي» lose their last letter, «أروى»
/// gets another one. So words go on paper as stamps (`core/text_stamps.dart`), and the library writes only the codes under
/// the squares of a card, which are Latin.
const _latinOnly = 'lib/features/cards/card_sheet_pdf.dart';

final _writes = RegExp(r'\bpw\.(Text|RichText|Paragraph|Header|Bullet)\(');

void main() {
  test('the PDF library writes no words of its own', () {
    final sources = walk(dirs: ['lib'], where: (p) => p.endsWith('.dart'));
    expect(sources, isNotEmpty);
    expect(hits(sources, _writes, allow: {_latinOnly}), isEmpty);
  });

  test('and on a card only a code', () {
    final source = File(_latinOnly).readAsStringSync();
    expect(_writes.allMatches(source), hasLength(1));
    expect(source, matches(RegExp(r'pw\.Text\(\s*codeText,')));
  });
}
