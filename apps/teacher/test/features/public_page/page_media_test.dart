import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/public_page/page_media.dart';

Uint8List _png(int w, int h, {im.Color? color, bool clear = false}) {
  final p = im.Image(width: w, height: h, numChannels: clear ? 4 : 3);
  im.fill(
    p,
    color: clear
        ? im.ColorRgba8(0, 0, 0, 0)
        : (color ?? im.ColorRgb8(200, 30, 30)),
  );
  return Uint8List.fromList(im.encodePng(p));
}

im.Image _fit(PageMedia kind, Uint8List bytes) =>
    im.decodeJpg(fitPageMedia((kind, bytes)))!;

void main() {
  test('a photo becomes a square logo, no bigger than needed', () {
    final big = _fit(PageMedia.logo, _png(1200, 1600));
    expect((big.width, big.height), (512, 512));
    // A small one is not blown up.
    final small = _fit(PageMedia.logo, _png(300, 200));
    expect((small.width, small.height), (200, 200));
    expect(small.getPixel(100, 100).r, greaterThan(150));
  });

  test('a wide mark keeps all of its words, on white', () {
    final logo = _fit(PageMedia.logo, _png(900, 200));
    expect((logo.width, logo.height), (512, 512));
    expect(logo.getPixel(256, 20).g, greaterThan(240), reason: 'white over it');
    expect(logo.getPixel(256, 256).g, lessThan(80));
    expect(logo.getPixel(60, 256).g, lessThan(80), reason: 'its edge is there');
  });

  test('what has no background gets a white one', () {
    final logo = _fit(PageMedia.logo, _png(400, 400, clear: true));
    expect(logo.getPixel(200, 200).r, greaterThan(240));
  });

  test('a cover is three times as wide as it is high', () {
    for (final (w, h) in [(4000, 3000), (3000, 4000), (6000, 1000)]) {
      final cover = _fit(PageMedia.cover, _png(w, h));
      expect((cover.width, cover.height), (1500, 500), reason: '$w x $h');
    }
    final small = _fit(PageMedia.cover, _png(990, 400));
    expect((small.width, small.height), (990, 330));
  });

  test('one that is no use says why', () {
    void refused(PageMedia kind, Uint8List bytes, String word) => expect(
      () => fitPageMedia((kind, bytes)),
      throwsA(
        isA<PageMediaError>().having(
          (e) => e.message,
          'message',
          contains(word),
        ),
      ),
    );
    refused(PageMedia.logo, Uint8List.fromList([1, 2, 3]), 'مش صورة');
    refused(PageMedia.logo, _png(100, 100), 'صغيرة');
    refused(PageMedia.cover, _png(800, 800), 'أعرض');
  });
}
