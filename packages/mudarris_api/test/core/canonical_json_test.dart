import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

void main() {
  test('sorts keys recursively and keeps array order', () {
    expect(canonicalJson({'b': 1, 'a': {'d': [3, {'z': 1, 'y': 2}], 'c': null}}),
        '{"a":{"c":null,"d":[3,{"y":2,"z":1}]},"b":1}');
    expect(canonicalJson({'x': 1, 'y': 2}), canonicalJson({'y': 2, 'x': 1}));
  });

  test('scalars and non-ASCII', () {
    expect(canonicalJson({'b': 'ب'}), '{"b":"ب"}');
    expect(canonicalJson('s'), '"s"');
    expect(canonicalJson(null), 'null');
    expect(canonicalJson([null]), '[null]');
  });

  test('distinguishes different values', () {
    expect(canonicalJson({'a': '1'}), isNot(canonicalJson({'a': 1})));
    expect(canonicalJson([1, 2]), isNot(canonicalJson([2, 1])));
  });

  test('keeps a __proto__ own key', () {
    final withProto = jsonDecode('{"a":1,"__proto__":{"x":1}}');
    expect(canonicalJson(withProto), '{"__proto__":{"x":1},"a":1}');
    expect(canonicalJson(withProto), isNot(canonicalJson({'a': 1})));
  });

  test('integral doubles encode like JS numbers', () {
    expect(canonicalJson(jsonDecode('{"a":1.0,"b":[2.0,-3.0],"c":1.5}')),
        '{"a":1,"b":[2,-3],"c":1.5}');
    expect(canonicalJson(1.0), '1');
  });
}
