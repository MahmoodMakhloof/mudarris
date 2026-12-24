import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/exam_paper/exam_paper_kit.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_layout.dart';

import '../../support/fake_paper.dart';
import '../../support/fake_results.dart';

void main() {
  group('how the class can get the paper', () {
    test('one paper for all when nothing is shuffled', () {
      final kit = paperKit();
      expect(kit.models, 1);
      expect(kit.plans, [PaperPlan.same, PaperPlan.each]);
    });

    test('models when only the order changes', () {
      final kit = paperKit(shuffle: true);
      expect(kit.models, 4);
      expect(kit.plans, [PaperPlan.models, PaperPlan.each]);
      List<String> order(int m) => [
        for (final q in kit.sheetOf(model: m).questions) q.question.id,
      ];
      expect(order(1), isNot(order(2)));
      expect({...order(1)}, {...order(2)});
    });

    test('a paper for each student when they get different questions', () {
      final kit = paperKit(perStudent: 6);
      expect(kit.models, 0);
      expect(kit.plans, [PaperPlan.each]);
      expect(
        kit.answerSheets(PaperPlan.each, SheetSize.half, named: true),
        hasLength(3),
      );
    });
  });

  group('what is printed', () {
    test('a named sheet for each student, dealt so that neighbours differ', () {
      final kit = paperKit(shuffle: true);
      final sheets = kit.answerSheets(
        PaperPlan.models,
        SheetSize.half,
        named: true,
        models: 2,
      );
      expect(
        [for (final s in sheets) s.studentName],
        ['أحمد علي', 'منى سعيد', 'يوسف كريم'],
      );
      expect([for (final s in sheets) s.modelLetter], ['أ', 'ب', 'أ']);
      expect([for (final s in sheets) s.code!.model], [1, 2, 1]);
      expect(sheets.first.code!.studentId, resStudent1);
    });

    test('sheets to photocopy have no name, two on a page', () {
      final kit = paperKit(shuffle: true);
      final sheets = kit.answerSheets(
        PaperPlan.models,
        SheetSize.half,
        named: false,
        models: 3,
      );
      expect([for (final s in sheets) s.code!.model], [1, 1, 2, 2, 3, 3]);
      expect(sheets.every((s) => s.code!.studentId == null), isTrue);
    });

    test('the key has the right circles filled and nothing to scan', () {
      final kit = paperKit(shuffle: true, numeric: 1, essays: 1);
      final key = kit.keys(PaperPlan.models, SheetSize.half, models: 2);
      expect(key, hasLength(2));
      expect(key.first.code, isNull);
      final rows = kit.rowsOf(kit.sheetOf(model: 1), SheetSize.half)!.rows;
      for (final (i, q) in rows.indexed) {
        expect(key.first.filled![i].map(q.originalOf), [1]);
      }
      expect(key.first.note, contains('5'));
    });

    test(
      'questions without circles are not on the sheet but are said on it',
      () {
        final kit = paperKit(mcq: 3, numeric: 1, essays: 1);
        final sheet = kit
            .answerSheets(PaperPlan.same, SheetSize.half, named: true)
            .first;
        expect([for (final r in sheet.rows) r.number], [1, 2, 3]);
        expect(sheet.byHand, [4, 5]);
        expect(kit.byHand, isTrue);
        expect(paperKit().byHand, isFalse);
      },
    );

    test('the paper follows the number of questions, and too many say so', () {
      expect(paperKit(mcq: 51).sizeOf(PaperPlan.same), SheetSize.half);
      expect(paperKit(mcq: 80).sizeOf(PaperPlan.same), SheetSize.full);
      final none = paperKit(mcq: 0, essays: 2);
      expect(none.hasCircles, isFalse);
      expect(none.sizeOf(PaperPlan.same), isNull);
    });

    test('what the papers are out of', () {
      expect(paperKit(essays: 1).papersTotal(PaperPlan.same).toWire(), '25.00');
      expect(
        paperKit(perStudent: 6).papersTotal(PaperPlan.each).toWire(),
        '12.00',
      );
    });
  });

  group('what a sheet says', () {
    SheetCode codeOf(ExamPaperKit kit, {String? student, int? model}) =>
        SheetCode(
          examId: kit.exam.id,
          studentId: student,
          model: model,
          size: SheetSize.half,
          mark: kit.mark,
        );

    test('the printed letter becomes the original option', () {
      final kit = paperKit(shuffle: true);
      final rows = kit.rowsFor(codeOf(kit, model: 2))!;
      // Everybody who picks the right one, wherever it was printed.
      final right = [for (final q in rows.rows) q.printedOf(1)];
      final mark = kit.markOf(rows, right);
      expect(mark.right, 10);
      expect(mark.earned.toWire(), '20.00');
      expect(mark.of.toWire(), '20.00');
      expect(mark.answers.every((a) => a.selectedOption == 1), isTrue);
      // One wrong, one blank.
      final wrong = [...right];
      wrong[0] = (right[0]! + 1) % 4;
      wrong[1] = null;
      final less = kit.markOf(rows, wrong);
      expect((less.right, less.earned.toWire()), (8, '16.00'));
      expect(less.answers, hasLength(9));
    });

    test('a cancelled question counts for everybody', () {
      final kit = paperKit(
        change: (q) => [
          {...q.first, 'cancelled': true},
          ...q.skip(1),
        ],
      );
      final rows = kit.rowsFor(codeOf(kit))!;
      expect(kit.markOf(rows, List.filled(10, null)).earned.toWire(), '2.00');
    });

    test(
      'a sheet of another exam, of other questions, or of nobody is refused',
      () {
        final kit = paperKit(shuffle: true);
        expect(kit.rowsFor(codeOf(kit, student: resStudent1)), isNotNull);
        // Without a name or a model nobody knows whose order it is.
        expect(kit.rowsFor(codeOf(kit)), isNull);
        final changed = paperKit(shuffle: true, mcq: 9);
        expect(changed.mark, isNot(kit.mark));
        expect(changed.rowsFor(codeOf(kit, model: 1)), isNull);
        expect(
          kit.rowsFor(
            SheetCode(
              examId: resQ1,
              model: 1,
              size: SheetSize.half,
              mark: kit.mark,
            ),
          ),
          isNull,
        );
      },
    );

    test('changing the order after printing also makes the sheets old', () {
      expect(paperKit().mark, isNot(paperKit(shuffle: true).mark));
      expect(paperKit().mark, paperKit(status: 'running').mark);
    });
  });

  test('an English exam is laid out from the left', () {
    final kit = paperKit(
      change: (l) => [
        for (final q in l) {...q, 'text': 'Choose the correct answer'},
      ],
    );
    expect(kit.ltr, isTrue);
    expect(paperKit().ltr, isFalse);
    expect(kit.paperHead(const Marks(2000)).time, 'Time: 45 minutes');
  });
}
