import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as im;
import 'package:mudarris_api/mudarris_api.dart';

/// Every picture leaves the phone as this.
const kPageMediaType = 'image/jpeg';

/// The server takes 512 KB for a logo and 1.5 MB for a cover; both fit well under it.
const kLogoSide = 512;
const kCoverWidth = 1500;
const kCoverHeight = 500;

/// A picture that cannot be used, in the teacher's words.
class PageMediaError implements Exception {
  const PageMediaError(this.message);

  final String message;

  @override
  String toString() => 'PageMediaError: $message';
}

/// [bytes] as the page shows them: a square logo, or a cover three times as wide as it is high. On white, because a logo
/// without a background would vanish on a dark screen. Runs in an isolate.
Uint8List fitPageMedia((PageMedia, Uint8List) job) {
  final (kind, bytes) = job;
  im.Image? decoded;
  try {
    decoded = im.decodeImage(bytes);
  } on Object {
    decoded = null;
  }
  if (decoded == null) {
    throw const PageMediaError('الملف ده مش صورة. اختار صورة تانية.');
  }
  final upright = im.bakeOrientation(decoded);
  final flat = im.Image(width: upright.width, height: upright.height);
  im.fill(flat, color: im.ColorRgb8(255, 255, 255));
  im.compositeImage(flat, upright);
  final fitted = kind == PageMedia.logo ? _logo(flat) : _cover(flat);
  return Uint8List.fromList(im.encodeJpg(fitted, quality: 88));
}

/// A face or a badge is cut to a square, a little above its middle; a wide or a tall mark keeps all its words, with white
/// around it.
im.Image _logo(im.Image p) {
  final short = math.min(p.width, p.height), long = math.max(p.width, p.height);
  if (short < 128) {
    throw const PageMediaError('الصورة صغيرة أوي. اختار صورة أوضح.');
  }
  if (long <= short * 1.6) {
    final square = im.copyCrop(
      p,
      x: (p.width - short) ~/ 2,
      y: (p.height - short) ~/ 4,
      width: short,
      height: short,
    );
    return _resize(
      square,
      math.min(short, kLogoSide),
      math.min(short, kLogoSide),
    );
  }
  final k = kLogoSide * 0.88 / long;
  final w = math.max(1, (p.width * k).round());
  final h = math.max(1, (p.height * k).round());
  final out = im.Image(width: kLogoSide, height: kLogoSide);
  im.fill(out, color: im.ColorRgb8(255, 255, 255));
  return im.compositeImage(
    out,
    _resize(p, w, h),
    dstX: (kLogoSide - w) ~/ 2,
    dstY: (kLogoSide - h) ~/ 2,
  );
}

im.Image _cover(im.Image p) {
  const ratio = kCoverWidth / kCoverHeight;
  final wide = p.width / p.height > ratio;
  final w = wide ? (p.height * ratio).round() : p.width;
  final h = wide ? p.height : (p.width / ratio).round();
  // The server's least: 960 by 320.
  if (w < 960 || h < 320) {
    throw const PageMediaError(
      'الصورة صغيرة على الغلاف. اختار صورة أعرض من كده.',
    );
  }
  final cut = im.copyCrop(
    p,
    x: (p.width - w) ~/ 2,
    y: (p.height - h) ~/ 2,
    width: w,
    height: h,
  );
  return w <= kCoverWidth ? cut : _resize(cut, kCoverWidth, kCoverHeight);
}

im.Image _resize(im.Image p, int w, int h) => im.copyResize(
  p,
  width: w,
  height: h,
  interpolation: im.Interpolation.average,
);
