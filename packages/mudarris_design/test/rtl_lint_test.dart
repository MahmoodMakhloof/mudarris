import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _forbidden = RegExp(
  r'EdgeInsets\.only\(\s*(left|right)'
  r'|Alignment\.(centerLeft|centerRight|topLeft|topRight|bottomLeft|bottomRight)'
  r'|TextAlign\.(left|right)'
  r'|Positioned\(\s*(left|right)',
);

void main() {
  test('lib/ uses only directional (RTL-safe) layout APIs', () {
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => !f.path.endsWith('tokens.g.dart'))
        .toList();
    expect(files, isNotEmpty, reason: 'no Dart sources found under lib/');

    final hits = <String>[];
    for (final f in files) {
      for (final m in _forbidden.allMatches(f.readAsStringSync())) {
        hits.add('${f.path}: ${m.group(0)}');
      }
    }
    expect(hits, isEmpty);
  });

  test('the lint pattern catches physical-direction APIs', () {
    for (final bad in [
      'EdgeInsets.only(left: 4)',
      'EdgeInsets.only(\n  right: 4)',
      'Alignment.centerLeft',
      'Alignment.bottomRight',
      'TextAlign.right',
      'Positioned( left: 0',
    ]) {
      expect(_forbidden.hasMatch(bad), isTrue, reason: bad);
    }
    expect(_forbidden.hasMatch('EdgeInsetsDirectional.only(start: 4)'), isFalse);
    expect(_forbidden.hasMatch('AlignmentDirectional.centerStart'), isFalse);
  });
}
