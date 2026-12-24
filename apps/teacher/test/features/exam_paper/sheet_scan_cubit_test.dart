import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/features/exam_paper/exam_paper_kit.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_layout.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_photo.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_reader.dart';
import 'package:mudarris_teacher/features/exam_paper/sheet_scan_cubit.dart';

import '../../support/fake_exam_results.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_paper.dart';
import '../../support/fake_results.dart';

void main() {
  late ExamPaperKit kit;
  late FakeExamResultsAccess results;
  late FakeSheetCamera camera;
  late SheetScanCubit cubit;
  late DateTime now;

  /// What the next photos show.
  late SheetScan Function() next;

  void start({ExamPaperKit? with_}) {
    kit = with_ ?? paperKit();
    results = FakeExamResultsAccess();
    camera = FakeSheetCamera();
    now = DateTime(2026, 12, 24, 12);
    next = () => cleanScan(List.filled(10, 1));
    cubit = SheetScanCubit(
      kit: kit,
      results: results,
      shots: camera.shots,
      now: () => now,
      read: (jpeg, layout, options) async => next(),
    );
  }

  String code({String? student, int? model}) => SheetCode(
    examId: kit.exam.id,
    studentId: student,
    model: model,
    size: SheetSize.half,
    mark: kit.mark,
  ).encode();

  /// [times] photos of what lies under the camera, 300 ms apart.
  Future<void> see(String code, {int times = 2}) async {
    for (var i = 0; i < times; i++) {
      now = now.add(const Duration(milliseconds: 300));
      camera.see(code);
      await pumpEventQueue();
    }
  }

  /// The sheet was taken away.
  void away() => now = now.add(const Duration(seconds: 2));

  tearDown(() => cubit.close());

  test(
    'a sheet is saved once, on the second photo that says the same',
    () async {
      start();
      await see(code(student: resStudent1), times: 1);
      expect(results.papers, isEmpty);
      expect(cubit.state.hint, ScanHint.reading);
      await see(code(student: resStudent1), times: 5);
      final sent = results.papers.single;
      expect(sent['studentId'], resStudent1);
      expect(sent['answers'], hasLength(10));
      expect(sent['total'], '20.00');
      expect(sent.containsKey('model'), isFalse);
      final saved = cubit.state.saved.single;
      expect((saved.mark.earned.toWire(), saved.again), ('20.00', false));
      expect(cubit.state.done, {resStudent1});
    },
  );

  test('two photos that differ are not believed until two agree', () async {
    start();
    var n = 0;
    next = () => cleanScan([
      for (var i = 0; i < 10; i++) i == 0 ? (n++ == 0 ? 2 : 1) : 1,
    ]);
    await see(code(student: resStudent1));
    expect(results.papers, isEmpty);
    await see(code(student: resStudent1), times: 1);
    expect(results.papers, hasLength(1));
    expect(cubit.state.saved.single.mark.right, 10);
  });

  test(
    'a row in doubt waits for the teacher, and what they say is saved',
    () async {
      start();
      next = () => cleanScan(List.filled(10, 1), doubt: {3});
      await see(code(student: resStudent1), times: 4);
      expect(results.papers, isEmpty);
      expect(cubit.state.check!.doubtful, [3]);
      await cubit.settle(resStudent1, {3: null});
      expect(results.papers.single['answers'], hasLength(9));
      expect(cubit.state.check, isNull);
      expect(cubit.state.saved.single.mark.earned.toWire(), '18.00');
    },
  );

  test('one sure photo is enough for a row the other only guessed', () async {
    start();
    var n = 0;
    next = () =>
        cleanScan(List.filled(10, 1), doubt: n++ == 0 ? {3} : const {});
    await see(code(student: resStudent1));
    expect(cubit.state.check, isNull);
    expect(results.papers, hasLength(1));
  });

  test('a sheet without a name asks whose it is; the next one under the same '
      'code is another student', () async {
    start();
    await see(code());
    expect(cubit.state.check!.studentId, isNull);
    await cubit.settle(resStudent1, const {});
    // Still there: nothing new.
    await see(code(), times: 3);
    expect(cubit.state.check, isNull);
    // The next one of the stack slid over it, with other answers.
    next = () => cleanScan(List.filled(10, 2));
    await see(code());
    await cubit.settle(resStudent2, const {});
    expect(
      [for (final p in results.papers) p['studentId']],
      [resStudent1, resStudent2],
    );
    // The same answers again, after the table was empty for a moment: a third student.
    away();
    await see(code());
    expect(cubit.state.check, isNotNull);
  });

  test('a sheet left for later is quiet until it comes back', () async {
    start();
    next = () => cleanScan(List.filled(10, 1), doubt: {0});
    await see(code(student: resStudent1));
    cubit.skip();
    await see(code(student: resStudent1), times: 4);
    expect(cubit.state.check, isNull);
    away();
    await see(code(student: resStudent1));
    expect(cubit.state.check, isNotNull);
    expect(results.papers, isEmpty);
  });

  test(
    'the model goes with the sheet, and its letters are read by it',
    () async {
      start(with_: paperKit(shuffle: true));
      final rows = kit.rowsOf(kit.sheetOf(model: 2), SheetSize.half)!.rows;
      next = () => cleanScan([for (final q in rows) q.printedOf(1)]);
      await see(code(student: resStudent1, model: 2));
      expect(results.papers.single['model'], 2);
      expect(cubit.state.saved.single.mark.right, 10);
    },
  );

  test('says why a sheet is not taken', () async {
    start();
    await see('MDR-CARD', times: 1);
    expect(cubit.state.hint, ScanHint.notSheet);
    await see(
      const SheetCode(
        examId: fakeExamId2,
        size: SheetSize.half,
        mark: 'aaaaaa',
      ).encode(),
      times: 1,
    );
    expect(cubit.state.hint, ScanHint.otherExam);
    await see(
      const SheetCode(
        examId: fakeExamId,
        size: SheetSize.half,
        mark: 'aaaaaa',
      ).encode(),
      times: 1,
    );
    expect(cubit.state.hint, ScanHint.oldPrint);
    next = () => const SheetScan(problem: SheetProblem.corners);
    await see(code(student: resStudent1), times: 1);
    expect(cubit.state.hint, ScanHint.corners);
    next = () => const SheetScan(problem: SheetProblem.light);
    await see(code(student: resStudent1), times: 1);
    expect(cubit.state.hint, ScanHint.light);
    results.put(resultEntry(resStudent1));
    await pumpEventQueue();
    await see(code(student: resStudent1), times: 1);
    expect(cubit.state.hint, ScanHint.online);
    expect(results.papers, isEmpty);
  });

  test('what was marked by hand stays, and an unchanged sheet is not sent '
      'again', () async {
    start(with_: paperKit(numeric: 1));
    results.paperCopies['$fakeExamId:$resStudent1'] = PaperCopy(
      answers: [PaperAnswer(paperQ(11), numericMarkedCorrect: true)],
    );
    await see(code(student: resStudent1));
    final answers = results.papers.single['answers']! as List;
    expect(answers, hasLength(11));
    expect(answers.last, {
      'questionId': paperQ(11),
      'numericMarkedCorrect': true,
    });
    // Photographed again tomorrow: the same thing.
    results.paperCopies['$fakeExamId:$resStudent1'] = PaperCopy(
      answers: [
        for (var i = 1; i <= 10; i++) PaperAnswer(paperQ(i), selectedOption: 1),
        PaperAnswer(paperQ(11), numericMarkedCorrect: true),
      ],
    );
    away();
    await see(code(student: resStudent1));
    expect(results.papers, hasLength(1));
    expect(cubit.state.saved.single.again, isTrue);
  });

  test(
    'a sheet that could not be saved says so and can be tried again',
    () async {
      start();
      results.paperError = const ExamResultInputError('validation_failed');
      final failed = <bool>[];
      final sub = cubit.stream.listen((s) => failed.add(s.failed));
      await see(code(student: resStudent1));
      expect(failed, contains(true));
      expect(cubit.state.saved, isEmpty);
      results.paperError = null;
      await see(code(student: resStudent1));
      expect(cubit.state.saved, hasLength(1));
      await sub.cancel();
    },
  );

  test('a settled sheet that could not be saved stays to be settled', () async {
    start();
    await see(code());
    results.paperError = const ExamResultInputError('validation_failed');
    expect(await cubit.settle(resStudent1, const {}), isFalse);
    expect(cubit.state.check, isNotNull);
    results.paperError = null;
    expect(await cubit.settle(resStudent1, const {}), isTrue);
    expect(cubit.state.check, isNull);
  });
}
