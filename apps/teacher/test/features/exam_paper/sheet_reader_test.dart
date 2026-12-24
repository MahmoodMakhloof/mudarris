import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:mudarris_teacher/features/exam_paper/sheet_layout.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_photo.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_reader.dart';

/// A photo of a sheet drawn from its layout: [ink] says how dark each circle is filled (0 to 1).
GreyPhoto _draw(
  SheetLayout l,
  double Function(int question, int option) ink, {
  double turn = 0,
  double tilt = 0,
  int paper = 200,
  int black = 40,
  bool withHead = true,
  int hideCorner = -1,
  double fit = 0.86,
}) {
  const w = 720, h = 960;
  final data = Uint8List(w * h)..fillRange(0, w * h, paper ~/ 2);
  final scale = math.min(w / l.size.width, h / l.size.height) * fit;
  final squares = [
    for (final (i, c) in l.corners.indexed)
      if (i != hideCorner) (c, l.cornerSide / 2),
    (l.midLeft, l.midSide / 2),
    (l.midRight, l.midSide / 2),
    if (withHead) (l.head, l.headSide / 2),
  ];
  final circles = [
    for (var q = 0; q < l.questions; q++)
      for (var o = 0; o < l.options; o++) (l.bubble(q, o), ink(q, o)),
  ];
  final c = math.cos(turn), s = math.sin(turn);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final u = (x - w / 2) / scale, v = (y - h / 2) / scale;
      // Farther away towards the bottom.
      final k = 1 + tilt * v / l.size.height;
      final mx = (u * c + v * s) * k + l.size.width / 2;
      final my = (-u * s + v * c) * k + l.size.height / 2;
      if (mx < 0 || my < 0 || mx > l.size.width || my > l.size.height) continue;
      var tone = paper.toDouble();
      for (final (at, half) in squares) {
        if ((mx - at.x).abs() < half && (my - at.y).abs() < half) {
          tone = black.toDouble();
        }
      }
      for (final (at, dark) in circles) {
        final dx = mx - at.x, dy = my - at.y;
        if (dx.abs() > 3 || dy.abs() > 3) continue;
        final r = math.sqrt(dx * dx + dy * dy);
        if ((r - l.bubbleRadius).abs() < 0.16) tone = paper * 0.55;
        if (r < l.bubbleRadius * 0.9) tone = paper - (paper - black) * dark;
      }
      data[y * w + x] = tone.round();
    }
  }
  return GreyPhoto(w, h, data);
}

void main() {
  final layout = SheetLayout(size: SheetSize.half, questions: 12, options: 4);
  final four = List.filled(12, 4);
  int right(int q) => (q * 7 + 1) % 4;

  test('reads a sheet held straight, turned, upside down and tilted', () {
    for (final (turn, tilt, fit) in [
      (0.0, 0.0, 0.86),
      (0.12, 0.08, 0.86),
      (-0.15, -0.1, 0.8),
      (math.pi, 0.05, 0.86),
      (math.pi / 2, 0.0, 0.7),
    ]) {
      final r = readSheet(
        _draw(
          layout,
          (q, o) => o == right(q) ? 0.8 : 0,
          turn: turn,
          tilt: tilt,
          fit: fit,
        ),
        layout,
        four,
      );
      expect(r.problem, isNull, reason: 'turn $turn tilt $tilt');
      expect(
        [for (final row in r.reading!.rows) (row.picked, row.sure)],
        [for (var q = 0; q < 12; q++) (right(q), true)],
      );
    }
  });

  test('blank, two circles, and a trace beside the answer are told apart', () {
    final r = readSheet(
      _draw(
        layout,
        (q, o) => switch (q) {
          0 => 0,
          1 => o < 2 ? 0.8 : 0,
          // Rubbed out well: the other one is the answer.
          2 => o == 0 ? 0.8 : (o == 3 ? 0.15 : 0),
          // Rubbed out badly: nobody can say.
          3 => o == 0 ? 0.8 : (o == 3 ? 0.35 : 0),
          _ => o == right(q) ? 0.8 : 0,
        },
      ),
      layout,
      four,
    ).reading!;
    expect(r.rows[0].state, RowState.blank);
    expect(r.rows[0].picked, isNull);
    expect(r.rows[1].state, RowState.several);
    expect((r.rows[2].sure, r.rows[2].picked), (true, 0));
    expect((r.rows[3].sure, r.rows[3].picked), (false, 0));
    expect(r.rows.skip(4).every((x) => x.sure), isTrue);
  });

  test('says what is wrong with a photo instead of guessing', () {
    double none(int q, int o) => 0;
    expect(
      readSheet(_draw(layout, none, hideCorner: 2), layout, four).problem,
      SheetProblem.corners,
    );
    expect(
      readSheet(
        GreyPhoto(720, 960, Uint8List(720 * 960)..fillRange(0, 720 * 960, 120)),
        layout,
        four,
      ).problem,
      SheetProblem.corners,
    );
    // Without the small square there is no telling which way is up.
    expect(
      readSheet(_draw(layout, none, withHead: false), layout, four).reading,
      isNull,
    );
  });

  group('photos of printed sheets', () {
    // Made from the PDF the app prints: filled in pen and in pencil, bent, tilted, under a shadow. They hold the printer and
    // the reader to the same millimetres.
    for (final name in ['half', 'full']) {
      final truth =
          jsonDecode(
                File(
                  'test/fixtures/answer_sheets/$name.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final jpeg = File(
        'test/fixtures/answer_sheets/$name.jpg',
      ).readAsBytesSync();
      final l = SheetLayout(
        size: SheetSize.decode(truth['size'] as String)!,
        questions: truth['questions'] as int,
        options: truth['options'] as int,
        ltr: truth['ltr'] as bool,
      );
      final rows = (truth['rows'] as List).cast<Map<String, dynamic>>();

      testWidgets('$name: no row is wrong, and the messy ones are asked about '
          'with their picture', (tester) async {
        final scan = (await tester.runAsync(
          () => scanPhoto(jpeg, l, List.filled(l.questions, l.options)),
        ))!;
        expect(scan.problem, isNull);
        for (final (q, t) in rows.indexed) {
          final got = scan.rows![q];
          if (t['kind'] == 'fill' || t['kind'] == 'blank') {
            expect((got.sure, got.picked), (true, t['picked']), reason: '$q');
          } else if (got.sure) {
            expect(got.picked, t['picked'], reason: '$q ${t['kind']}');
          }
          if (t['kind'] == 'two') expect(got.sure, isFalse, reason: '$q');
          expect(scan.strips.containsKey(q), !got.sure);
        }
        final strip = im.decodePng(scan.strips.values.first)!;
        // As long as a row with its number, not the whole page.
        expect(strip.width, greaterThan(strip.height * 3));
      });
    }
  });
}
