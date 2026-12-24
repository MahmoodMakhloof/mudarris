import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as im;
import 'package:mudarris_design/mudarris_design.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// A piece of text as a picture, with its size on paper in points.
class Stamp {
  const Stamp(this.image, this.width, this.height, this.direction);

  final pw.ImageProvider image;
  final double width;
  final double height;

  /// The direction the text is read in.
  final TextDirection direction;

  /// As it is, or smaller where [maxWidth] is less.
  pw.Widget at([double maxWidth = double.infinity]) {
    final k = width <= maxWidth ? 1.0 : maxWidth / width;
    return pw.Image(image, width: width * k, height: height * k);
  }
}

/// Text for printing, drawn by Flutter's own engine and stamped on the pages as pictures. It has to come out of the printer
/// the way it looks on the screen, and the PDF library's own shaping does not promise that: a question mixes Arabic,
/// English, units, powers and signs, and even a plain name loses its last letter («هادي», «ثانوي») or gets another one
/// («أروى»). Each text is drawn once however many copies are printed, so the file stays small.
class TextStamps {
  TextStamps({this.dpi = 240});

  final double dpi;
  final _cache = <String, Future<Stamp>>{};

  /// [size] and [maxWidth] in points. Without [direction] the text is read in the direction of its first letter. A text on a
  /// colour is [clear]: only its letters, with no paper behind them.
  Future<Stamp> text(
    String text, {
    required double size,
    double maxWidth = double.infinity,
    FontWeight weight = FontWeight.w400,
    double height = 1.45,
    Color color = MdPalette.ink,
    TextDirection? direction,
    TextAlign align = TextAlign.start,
    int? maxLines,
    bool clear = false,
  }) {
    final dir = direction ?? readingDirection(text);
    final key =
        '$size|$maxWidth|${weight.value}|$height|${color.toARGB32()}|$dir|$align|$maxLines|$clear|$text';
    return _cache[key] ??= _draw(
      TextPainter(
        text: TextSpan(
          text: text,
          style: MdType.body.copyWith(
            fontSize: size,
            fontWeight: weight,
            height: height,
            color: color,
          ),
        ),
        textDirection: dir,
        textAlign: align,
        maxLines: maxLines,
        ellipsis: maxLines == null ? null : '…',
      )..layout(maxWidth: maxWidth),
      dir,
      clear: clear,
    );
  }

  Future<Stamp> _draw(
    TextPainter p,
    TextDirection dir, {
    required bool clear,
  }) async {
    final k = dpi / PdfPageFormat.inch;
    final w = (p.width * k).ceil().clamp(1, 8000);
    final h = (p.height * k).ceil().clamp(1, 8000);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (!clear) canvas.drawColor(MdPalette.paper, BlendMode.src);
    canvas.scale(k);
    p.paint(canvas, Offset.zero);
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    picture.dispose();
    final raw = await image.toByteData(
      format: clear ? ui.ImageByteFormat.png : ui.ImageByteFormat.rawRgba,
    );
    image.dispose();
    p.dispose();
    if (clear) {
      return Stamp(
        pw.MemoryImage(raw!.buffer.asUint8List()),
        w / k,
        h / k,
        dir,
      );
    }
    // A JPEG goes into the file as it is; a bitmap would stay in memory whole until the file is written.
    final jpeg = im.encodeJpg(
      im.Image.fromBytes(
        width: w,
        height: h,
        bytes: raw!.buffer,
        numChannels: 4,
      ),
      quality: 88,
    );
    return Stamp(pw.MemoryImage(jpeg), w / k, h / k, dir);
  }
}
