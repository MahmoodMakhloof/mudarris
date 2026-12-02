import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/secure/pbkdf2.dart';

String _run(String p, String s, int c, int len) => pbkdf2HmacSha256(
  password: utf8.encode(p),
  salt: utf8.encode(s),
  iterations: c,
  length: len,
).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  // RFC 7914 section 11 / widely published PBKDF2-HMAC-SHA256 vectors.
  test('known vectors', () {
    expect(
      _run('password', 'salt', 1, 32),
      '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    );
    expect(
      _run('password', 'salt', 2, 32),
      'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
    );
    expect(
      _run('password', 'salt', 4096, 32),
      'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
    );
    expect(
      _run('passwd', 'salt', 1, 64),
      '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc'
      '49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783',
    );
  });

  test('bad arguments', () {
    expect(() => _run('p', 's', 0, 32), throwsArgumentError);
    expect(() => _run('p', 's', 1, 0), throwsArgumentError);
  });
}
