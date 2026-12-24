import 'dart:convert';
import 'dart:io';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

void main() {
  test('reads an InstaPay address as the server does', () {
    final cases =
        jsonDecode(
              File('test/fixtures/instapay.vectors.json').readAsStringSync(),
            )
            as List;
    expect(cases, isNotEmpty);
    for (final [input, out] in cases.cast<List<dynamic>>()) {
      expect(canonicalInstapay(input as String), out, reason: '«$input»');
    }
    expect(canonicalInstapay(null), isNull);
  });
}
