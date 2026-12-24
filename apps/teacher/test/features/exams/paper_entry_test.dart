import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/features/exams/exam_routes.dart';
import 'package:mudarris_teacher/features/exams/paper_entry_page.dart';
import 'package:mudarris_teacher/features/exams/paper_sheet.dart';

import '../../support/exam_shell.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_exam_results.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_results.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _grader = ['view_exams', 'view_results', 'grade_exams'];

ExamEntry paperExam({String status = 'ready', bool shuffleOptions = false}) =>
    ExamEntry(
      ExamRow.fromJson({
        ...examJson(fakeExamId, status: status, kind: 'paper'),
        'shuffleOptions': shuffleOptions,
      }),
      pending: false,
    );

ExamQuestionFile mixedFile({bool withEssay = false}) => buildFile('questions', [
  fileQuestion(resQ1, 1, marks: '2.00'),
  fileQuestion(resQ2, 2, type: 'numeric', marks: '3.00'),
  fileQuestion(resQ3, 3, type: 'essay', marks: '5.00', cancelled: !withEssay),
]);

void main() {
  group('PaperSheet (the set a student was printed)', () {
    test(
      'model number and order come from the shared question-set algorithm',
      () {
        final entry = paperExam(shuffleOptions: true);
        final file = mixedFile();
        final sheet = PaperSheet.build(
          exam: entry.exam,
          file: file,
          studentId: resStudent1,
        );
        final set = studentQuestionSet(
          settings: entry.exam.settings,
          questions: file.toFrozen(),
          studentId: resStudent1,
          attempt: 0,
        );
        expect(sheet.modelNumber, set.modelNumber);
        expect(sheet.modelNumber, inInclusiveRange(100, 999));
        expect(
          [for (final q in sheet.questions) q.question.id],
          [...set.questionIds, ...set.bonusIds],
        );
        final mcq = sheet.questions.firstWhere((q) => q.question.id == resQ1);
        expect(mcq.optionOrder, set.optionOrder[resQ1]);
        expect(mcq.optionOrder, isNotNull);
      },
    );

    test('printed position maps back to the original option and forth', () {
      final sheet = PaperSheet.build(
        exam: paperExam(shuffleOptions: true).exam,
        file: mixedFile(),
        studentId: resStudent1,
      );
      final mcq = sheet.questions.firstWhere((q) => q.question.id == resQ1);
      final order = mcq.optionOrder!;
      expect([...order]..sort(), [0, 1, 2, 3]);
      for (var p = 0; p < 4; p++) {
        expect(mcq.originalOf(p), order[p]);
        expect(mcq.printedOf(order[p]), p);
      }
    });

    test('without shuffling the printed position is the option itself', () {
      final sheet = PaperSheet.build(
        exam: paperExam().exam,
        file: mixedFile(),
        studentId: resStudent1,
      );
      final mcq = sheet.questions.firstWhere((q) => q.question.id == resQ1);
      expect(mcq.optionOrder, isNull);
      expect(mcq.originalOf(2), 2);
      expect(mcq.printedOf(2), 2);
    });

    test('the total counts the non-bonus set (cancelled included, R8); '
        'a cancelled essay does not count as an essay', () {
      final sheet = PaperSheet.build(
        exam: paperExam().exam,
        file: mixedFile(),
        studentId: resStudent1,
      );
      expect(sheet.total.toWire(), '10.00');
      expect(sheet.hasEssays, isFalse);
      final live = PaperSheet.build(
        exam: paperExam().exam,
        file: mixedFile(withEssay: true),
        studentId: resStudent1,
      );
      expect(live.hasEssays, isTrue);
    });

    test('bonus questions are shown after the set but not counted', () {
      final file = buildFile('questions', [
        fileQuestion(resQ1, 1, marks: '2.00'),
        fileQuestion(resQ2, 2, marks: '4.00', isBonus: true),
      ]);
      final sheet = PaperSheet.build(
        exam: paperExam().exam,
        file: file,
        studentId: resStudent1,
      );
      expect(sheet.total.toWire(), '2.00');
      expect(sheet.questions.last.bonus, isTrue);
      expect(sheet.questions.last.number, 2);
    });
  });

  group('roster page', () {
    late FakeExamResultsAccess results;
    late FakeExamsAccess exams;

    setUp(() {
      results = FakeExamResultsAccess();
    });

    Future<void> pump(
      WidgetTester tester, {
      ExamEntry? entry,
      List<String> perms = _grader,
    }) async {
      tallScreen(tester);
      exams = FakeExamsAccess(exams: [entry ?? paperExam()]);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('assistant', perms)),
          PaperEntryPage(
            exams: exams,
            results: results,
            students: FakeStudentsAccess([
              roster(resStudent1, 'أحمد علي'),
              roster(resStudent2, 'منى سعيد'),
            ]),
            examId: fakeExamId,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'lists the group and marks who has a sheet or an online result',
      (tester) async {
        results.entries = [
          resultEntry(resStudent1, source: 'paper', autoScore: '7.00'),
          resultEntry(resStudent2, source: 'online'),
        ];
        await pump(tester);
        expect(find.text('أحمد علي'), findsOneWidget);
        expect(find.text('اتسجّلت'), findsOneWidget);
        expect(find.text('حلّ أونلاين'), findsOneWidget);
        expect(find.textContaining('7/10'), findsOneWidget);
      },
    );

    testWidgets(
      'a draft exam shows the Arabic warning (R15), a ready one does not',
      (tester) async {
        await pump(tester, entry: paperExam(status: 'draft'));
        expect(find.byKey(const Key('draftWarning')), findsOneWidget);
        expect(find.text(kPaperDraftWarningAr), findsOneWidget);
        await pump(tester, entry: paperExam(status: 'ready'));
        expect(find.byKey(const Key('draftWarning')), findsNothing);
      },
    );

    testWidgets('only the named participants are listed when there are some', (
      tester,
    ) async {
      final entry = ExamEntry(
        ExamRow.fromJson({
          ...examJson(fakeExamId, kind: 'paper', participants: [resStudent2]),
        }),
        pending: false,
      );
      await pump(tester, entry: entry);
      expect(find.text('أحمد علي'), findsNothing);
      expect(find.text('منى سعيد'), findsOneWidget);
    });

    testWidgets('without grade_exams nothing is shown', (tester) async {
      await pump(tester, perms: const ['view_exams', 'view_results']);
      expect(find.text('أحمد علي'), findsNothing);
    });
  });

  group('sheet page', () {
    late FakeExamResultsAccess results;
    late FakeExamsAccess exams;
    late FakeExamFilesAccess files;

    setUp(() {
      results = FakeExamResultsAccess();
      files = FakeExamFilesAccess(questionsFile: mixedFile());
    });

    Future<void> pump(
      WidgetTester tester, {
      ExamEntry? entry,
      List<String> perms = _grader,
    }) async {
      tallScreen(tester);
      exams = FakeExamsAccess(exams: [entry ?? paperExam()]);
      await tester.pumpWidget(
        wrapApp(
          FakeAuthCubit(readyAs('assistant', perms)),
          PaperSheetPage(
            exams: exams,
            results: results,
            files: files,
            examId: fakeExamId,
            studentId: resStudent1,
            students: FakeStudentsAccess([roster(resStudent1, 'أحمد علي')]),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the total', (tester) async {
      await pump(tester);
      expect(find.text('الدرجة الكلية: 10'), findsOneWidget);
      // Everybody has the same paper: nothing to ask.
      expect(find.byKey(const Key('modelPicker')), findsNothing);
    });

    testWidgets(
      'a picked printed option is sent as the original option (shuffled)',
      (tester) async {
        final entry = paperExam(shuffleOptions: true);
        await pump(tester, entry: entry);
        final order = studentQuestionSet(
          settings: entry.exam.settings,
          questions: mixedFile().toFrozen(),
          studentId: resStudent1,
          attempt: 0,
        ).optionOrder[resQ1]!;
        // The class may have been given models: nothing is marked before the page knows which paper this is.
        expect(find.byKey(const Key('opt:$resQ1:2')), findsNothing);
        await tester.tap(find.byKey(const Key('model:own')));
        await tester.pump();
        // Printed position 2 ("ج").
        await tester.tap(find.byKey(const Key('opt:$resQ1:2')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('num:$resQ2:true')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('savePaper')));
        await tester.pumpAndSettle();
        final sent = results.papers.single;
        expect(sent['answers'], [
          {'questionId': resQ1, 'selectedOption': order[2]},
          {'questionId': resQ2, 'numericMarkedCorrect': true},
        ]);
        expect(sent['total'], '10.00');
        expect(sent['essays'], isFalse);
        expect(sent['override'], '');
      },
    );

    testWidgets('a photocopied model: its own letters, and changing the model '
        'keeps the same answers', (tester) async {
      final entry = paperExam(shuffleOptions: true);
      await pump(tester, entry: entry);
      List<int> orderOf(int model) => studentQuestionSet(
        settings: entry.exam.settings,
        questions: mixedFile().toFrozen(),
        studentId: paperModelSeed(fakeExamId, model),
        attempt: 0,
      ).optionOrder[resQ1]!;
      await tester.tap(find.byKey(const Key('model:1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('opt:$resQ1:2')));
      await tester.pump();
      final answer = orderOf(1)[2];
      // It was the other paper: the answer is the same words under another letter.
      await tester.tap(find.byKey(const Key('model:3')));
      await tester.pump();
      final chip = tester.widget<ChoiceChip>(
        find.byKey(Key('opt:$resQ1:${orderOf(3).indexOf(answer)}')),
      );
      expect(chip.selected, isTrue);
      await tester.tap(find.byKey(const Key('savePaper')));
      await tester.pumpAndSettle();
      expect(results.papers.single['model'], 3);
      expect(results.papers.single['answers'], [
        {'questionId': resQ1, 'selectedOption': answer},
      ]);
    });

    testWidgets(
      'tapping a chosen option again clears it; blank sheets send none',
      (tester) async {
        await pump(tester);
        await tester.tap(find.byKey(const Key('opt:$resQ1:1')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('opt:$resQ1:1')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('num:$resQ2:false')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('savePaper')));
        await tester.pumpAndSettle();
        expect(results.papers.single['answers'], [
          {'questionId': resQ2, 'numericMarkedCorrect': false},
        ]);
      },
    );

    testWidgets(
      'a typed total goes through as typed (Arabic digits normalised)',
      (tester) async {
        await pump(tester);
        await tester.enterText(find.byKey(const Key('overrideScore')), '٨٫٥');
        await tester.tap(find.byKey(const Key('savePaper')));
        await tester.pumpAndSettle();
        expect(results.papers.single['override'], '8.5');
      },
    );

    testWidgets('a refused sheet keeps the page and shows the Arabic message', (
      tester,
    ) async {
      results.paperError = const ExamResultInputError('marks_exceed_exam');
      await pump(tester);
      await tester.enterText(find.byKey(const Key('overrideScore')), '11');
      await tester.tap(find.byKey(const Key('savePaper')));
      await tester.pumpAndSettle();
      expect(find.text(errorMessageAr('marks_exceed_exam')), findsOneWidget);
      expect(find.byKey(const Key('savePaper')), findsOneWidget);
    });

    testWidgets('a set with an essay hides the typed total and says why', (
      tester,
    ) async {
      files.questionsFile = mixedFile(withEssay: true);
      await pump(tester);
      expect(find.byKey(const Key('overrideScore')), findsNothing);
      expect(find.byKey(const Key('essaysNote')), findsOneWidget);
      await tester.tap(find.byKey(const Key('savePaper')));
      await tester.pumpAndSettle();
      expect(results.papers.single['essays'], isTrue);
    });

    testWidgets(
      'the local copy is restored (R13): the feed hides correctness',
      (tester) async {
        final entry = paperExam(shuffleOptions: true);
        final order = studentQuestionSet(
          settings: entry.exam.settings,
          questions: mixedFile().toFrozen(),
          studentId: resStudent1,
          attempt: 0,
        ).optionOrder[resQ1]!;
        results.paperCopies['$fakeExamId:$resStudent1'] = PaperCopy(
          answers: [
            PaperAnswer(resQ1, selectedOption: order[3]),
            const PaperAnswer(resQ2, numericMarkedCorrect: false),
          ],
          overrideScore: '4.00',
        );
        await pump(tester, entry: entry);
        ChoiceChip chip(String key) =>
            tester.widget<ChoiceChip>(find.byKey(Key(key)));
        expect(chip('opt:$resQ1:3').selected, isTrue);
        expect(chip('opt:$resQ1:0').selected, isFalse);
        expect(chip('num:$resQ2:false').selected, isTrue);
        expect(chip('num:$resQ2:true').selected, isFalse);
        final field = tester.widget<TextField>(
          find.descendant(
            of: find.byKey(const Key('overrideScore')),
            matching: find.byType(TextField),
          ),
        );
        expect(field.controller!.text, '4');
      },
    );

    testWidgets('a draft exam shows the warning on the sheet too', (
      tester,
    ) async {
      await pump(tester, entry: paperExam(status: 'draft'));
      expect(find.byKey(const Key('draftWarning')), findsOneWidget);
    });

    testWidgets('a student with an online result is locked', (tester) async {
      results.entries = [resultEntry(resStudent1, source: 'online')];
      await pump(tester);
      expect(find.byKey(const Key('onlineLocked')), findsOneWidget);
      expect(find.text(errorMessageAr('result_is_online')), findsOneWidget);
      await tester.tap(find.byKey(const Key('savePaper')));
      await tester.pumpAndSettle();
      expect(results.papers, isEmpty);
    });

    testWidgets('the cached file is used first and the network is untouched', (
      tester,
    ) async {
      await pump(tester);
      expect(files.calls, ['local:questions']);
    });

    testWidgets('only when the cache is missing is the network file asked', (
      tester,
    ) async {
      files.localMissing = true;
      await pump(tester);
      expect(files.calls, ['local:questions', 'questions']);
    });

    testWidgets(
      'a file that cannot be had shows the Arabic message and retries',
      (tester) async {
        files.localMissing = true;
        files.questionsError = const ExamFileIntegrityError('x');
        await pump(tester);
        expect(
          find.text(examFilesErrorAr(const ExamFileIntegrityError('x'))),
          findsOneWidget,
        );
        files.questionsError = null;
        await tester.tap(find.byKey(const Key('retrySheet')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('paperTotal')), findsOneWidget);
      },
    );

    testWidgets('without grade_exams nothing is requested or shown', (
      tester,
    ) async {
      await pump(tester, perms: const ['view_exams', 'view_results']);
      expect(find.byKey(const Key('savePaper')), findsNothing);
      expect(files.calls, isEmpty);
    });
  });

  group('under the real router shell', () {
    late FakeExamResultsAccess results;

    setUp(() {
      results = FakeExamResultsAccess();
    });

    Future<ExamShell> pump(
      WidgetTester tester,
      String location, {
      List<String> perms = _grader,
      String role = 'assistant',
    }) => pumpExamShell(
      tester,
      location,
      results: results,
      files: FakeExamFilesAccess(questionsFile: mixedFile()),
      examList: [paperExam()],
      role: role,
      perms: perms,
    );

    testWidgets(
      'results > roster > sheet: saving records the sheet and goes back',
      (tester) async {
        await pump(tester, examResultsRoute(fakeExamId));
        await tester.tap(find.byKey(const Key('openPaper')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('paperStudent:$resStudent1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('paperTotal')), findsOneWidget);
        await tester.tap(find.byKey(const Key('opt:$resQ1:1')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('savePaper')));
        await tester.pumpAndSettle();
        expect(results.papers.single['answers'], [
          {'questionId': resQ1, 'selectedOption': 1},
        ]);
        // Back on the roster.
        expect(
          find.byKey(const Key('paperStudent:$resStudent1')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('savePaper')), findsNothing);
      },
    );

    testWidgets(
      'nested paper routes match by section prefix and need grade_exams',
      (tester) async {
        for (final loc in [
          examPaperRoute(fakeExamId),
          examPaperSheetRoute(fakeExamId, resStudent1),
        ]) {
          await pump(tester, loc, perms: const ['view_exams', 'view_results']);
          expect(find.byType(PaperEntryPage), findsNothing, reason: loc);
          expect(find.byType(PaperSheetPage), findsNothing, reason: loc);
        }
        await pump(tester, examPaperSheetRoute(fakeExamId, resStudent1));
        expect(find.byType(PaperSheetPage), findsOneWidget);
        await pump(tester, examPaperRoute(fakeExamId));
        expect(find.byType(PaperEntryPage), findsOneWidget);
      },
    );
  });
}
