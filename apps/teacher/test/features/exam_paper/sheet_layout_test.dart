import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_layout.dart';

const _exam = '0b9f7a52-44c1-4f0e-9a51-7c1e2f0a9b3d';
const _student = 'ffffffff-0000-4000-8000-00000000abcd';

void main() {
  group('the code on a sheet', () {
    test('comes back as it was, with and without a student or a model', () {
      for (final student in [_student, null]) {
        for (final model in [null, 1, 4]) {
          for (final size in SheetSize.values) {
            for (final ltr in [false, true]) {
              final text = SheetCode(
                examId: _exam,
                studentId: student,
                model: model,
                size: size,
                ltr: ltr,
                mark: 'a1b2c3',
              ).encode();
              // Short enough for large squares on a small print.
              expect(text.length, lessThan(70));
              final back = SheetCode.decode(text)!;
              expect(back.examId, _exam);
              expect(back.studentId, student);
              expect(back.model, model);
              expect(back.size, size);
              expect(back.ltr, ltr);
              expect(back.mark, 'a1b2c3');
            }
          }
        }
      }
    });

    test('any other code is not a sheet', () {
      final good = const SheetCode(
        examId: _exam,
        size: SheetSize.half,
        mark: 'a1b2c3',
      ).encode();
      for (final bad in [
        null,
        '',
        'MDR-AB12-CD34',
        'https://mudarris.online/s/x',
        good.replaceFirst('mdr1', 'mdr2'),
        good.replaceFirst('.', '.!'),
        good.substring(0, good.length - 7),
        '$good.x',
        good.replaceFirst(RegExp(r'\.5r0\.'), '.9r0.'),
        good.replaceFirst(RegExp(r'\.5r0\.'), '.5rx.'),
      ]) {
        expect(SheetCode.decode(bad), isNull, reason: '$bad');
      }
    });
  });

  group('where the circles are', () {
    test('every sheet from one question to a full one stays on its paper, away '
        'from the squares, and no two circles touch', () {
      for (final size in SheetSize.values) {
        for (var options = 2; options <= 6; options++) {
          final most = SheetLayout.capacity(size, options);
          for (final n in {1, 7, most ~/ 2, most - 1, most}) {
            for (final ltr in [false, true]) {
              final l = SheetLayout(
                size: size,
                questions: n,
                options: options,
                ltr: ltr,
              );
              final all = [
                for (var q = 0; q < n; q++)
                  for (var o = 0; o < options; o++) l.bubble(q, o),
              ];
              final edge = l.inset + l.cornerSide / 2 + l.bubbleRadius;
              for (final b in all) {
                expect(b.x, inInclusiveRange(edge, size.width - edge));
                expect(b.y, lessThan(size.height - edge - 8));
              }
              final apart = 2 * l.bubbleRadius + 1;
              for (var i = 0; i < all.length; i++) {
                for (var j = i + 1; j < all.length; j++) {
                  final dx = all[i].x - all[j].x, dy = all[i].y - all[j].y;
                  expect(dx * dx + dy * dy, greaterThan(apart * apart));
                }
              }
            }
          }
        }
      }
    });

    test('an Arabic sheet starts on the right, an English one on the left', () {
      SheetLayout of(bool ltr) => SheetLayout(
        size: SheetSize.half,
        questions: 20,
        options: 4,
        ltr: ltr,
      );
      final ar = of(false), en = of(true);
      expect(ar.bubble(0, 0).x, greaterThan(ar.bubble(0, 3).x));
      expect(ar.number(0).x, greaterThan(ar.bubble(0, 0).x));
      // The second column is on the other side.
      expect(ar.bubble(10, 0).x, lessThan(ar.bubble(0, 0).x));
      expect(en.bubble(0, 0).x, lessThan(en.bubble(0, 3).x));
      expect(en.bubble(10, 0).x, greaterThan(en.bubble(0, 0).x));
    });

    test('an exam goes on the smallest paper that holds it', () {
      expect(SheetLayout.sizeFor(20, 4), SheetSize.half);
      expect(SheetLayout.sizeFor(51, 4), SheetSize.half);
      expect(SheetLayout.sizeFor(52, 4), SheetSize.full);
      expect(SheetLayout.sizeFor(100, 4), SheetSize.full);
      expect(SheetLayout.sizeFor(101, 4), isNull);
    });
  });
}
