import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as im;

import 'sheet_layout.dart';
import 'sheet_reader.dart';

/// What came out of one photo: the rows, and a picture of each row the reader is not sure of; or why it could not be read.
class SheetScan {
  const SheetScan({this.rows, this.problem, this.strips = const {}});

  final List<RowReading>? rows;
  final SheetProblem? problem;

  /// PNG pictures of the doubtful rows, by row.
  final Map<int, Uint8List> strips;
}

/// Reads the answer sheet in a photo from the camera. The photo is unpacked by the phone and read on another thread, so the
/// camera view never stops moving.
Future<SheetScan> scanPhoto(
  Uint8List jpeg,
  SheetLayout layout,
  List<int> options,
) async {
  final codec = await ui.instantiateImageCodec(jpeg);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final width = image.width, height = image.height;
  final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  codec.dispose();
  if (raw == null) return const SheetScan(problem: SheetProblem.light);
  final pixels = TransferableTypedData.fromList([raw.buffer.asUint8List()]);
  return Isolate.run(() {
    final rgba = pixels.materialize().asUint8List();
    final grey = Uint8List(width * height);
    for (var i = 0, j = 0; i < grey.length; i++, j += 4) {
      grey[i] = (rgba[j] * 77 + rgba[j + 1] * 150 + rgba[j + 2] * 29) >> 8;
    }
    final photo = GreyPhoto(width, height, grey);
    final result = readSheet(photo, layout, options);
    final reading = result.reading;
    if (reading == null) return SheetScan(problem: result.problem);
    return SheetScan(
      rows: reading.rows,
      strips: {
        for (final (q, r) in reading.rows.indexed)
          if (!r.sure) q: _strip(photo, layout, reading, q),
      },
    );
  });
}

/// One row cut out of the photo and laid flat, as the student filled it.
Uint8List _strip(
  GreyPhoto photo,
  SheetLayout layout,
  SheetReading reading,
  int question,
) {
  const perMm = 9;
  final box = layout.row(question);
  final w = ((box.to.x - box.from.x) * perMm).round();
  final h = ((box.to.y - box.from.y) * perMm).round();
  final out = im.Image(width: w, height: h, numChannels: 1);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final at = reading.inPhoto((
        x: box.from.x + (x + 0.5) / perMm,
        y: box.from.y + (y + 0.5) / perMm,
      ));
      final px = at.x.round(), py = at.y.round();
      final inside =
          px >= 0 && py >= 0 && px < photo.width && py < photo.height;
      out.setPixelR(x, y, inside ? photo.data[py * photo.width + px] : 0);
    }
  }
  return im.encodePng(out);
}
