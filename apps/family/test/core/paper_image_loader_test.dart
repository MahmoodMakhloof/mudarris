import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_family/core/paper_image_loader.dart';

void main() {
  test('a hung storage request times out instead of spinning forever', () {
    final loader = HttpPaperImageLoader(
      MockClient((_) => Completer<http.Response>().future),
      timeout: const Duration(milliseconds: 50),
    );
    expect(
      loader.load('https://s.example/a.jpg'),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('403 maps to PaperImageForbidden', () {
    final loader = HttpPaperImageLoader(
      MockClient((_) async => http.Response('', 403)),
    );
    expect(
      loader.load('https://s.example/a.jpg'),
      throwsA(isA<PaperImageForbidden>()),
    );
  });
}
