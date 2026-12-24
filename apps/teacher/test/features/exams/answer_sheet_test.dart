import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/exams/answer_sheet.dart';

import '../../support/fake_exams.dart';
import '../../support/fake_results.dart';

/// Six one-mark questions of a shuffled exam: every student has their own order.
void main() {
  final ids = [
    for (var i = 1; i <= 6; i++) '00000000-0000-4000-8000-0000000000a$i',
  ];
  final file = buildFile('questions', [
    for (final (i, id) in ids.indexed) fileQuestion(id, i + 1),
  ]);
  final exam = ExamRow.fromJson(
    examJson(resExamId, status: 'finished')..['shuffleQuestions'] = true,
  );
  ExamResultRow result(List<Map<String, dynamic>> answers) =>
      ExamResultRow.fromJson(resultJson(resStudent1, answers: answers));

  test(
    'the whole paper, in the order this student had it, blanks included',
    () {
      final r = result([
        {'questionId': ids[0], 'selectedOption': 1, 'photoIds': <String>[]},
        {'questionId': ids[1], 'selectedOption': null, 'photoIds': <String>[]},
      ]);
      final sheet = sheetAnswers(r, exam: exam, questions: file);
      final own = studentQuestionSet(
        settings: exam.settings,
        questions: file.toFrozen(),
        studentId: resStudent1,
        attempt: r.attempt ?? 0,
      ).questionIds;
      expect([for (final a in sheet) a.question!.id], own);
      expect([for (final a in sheet) a.number], [1, 2, 3, 4, 5, 6]);
      expect(own, isNot(ids), reason: 'this student has another order');
      final byId = {for (final a in sheet) a.question!.id: a};
      expect(byId[ids[0]]!.blank, isFalse);
      expect(byId[ids[1]]!.blank, isTrue, reason: 'opened and left');
      expect(byId[ids[2]]!.blank, isTrue, reason: 'never opened');
      expect(byId[ids[2]]!.given, 'ما اتحلّش');
    },
  );

  test(
    'without the question file: what was answered, in the exam\'s order',
    () {
      final r = result([
        {'questionId': ids[4], 'selectedOption': 1, 'photoIds': <String>[]},
        {'questionId': ids[2], 'textAnswer': 'نص', 'photoIds': <String>[]},
      ]);
      expect([for (final a in sheetAnswers(r)) a.number], [1, 2]);
      final known = {
        for (final q in file.questions.where((q) => q.id == ids[2])) q.id: q,
      };
      final sheet = sheetAnswers(r, known: known);
      expect([for (final a in sheet) a.given], ['الاختيار ب', 'نص']);
      expect(sheet.last.number, 3);
      expect(sheetAnswers(result(const [])), isEmpty);
    },
  );

  group('what the student put down', () {
    ExamFileQuestion question(Map<String, dynamic> over) =>
        ExamFileQuestion.fromJson({
          ...fileQuestion(ids[0], 1),
          'options': ['بطارية', 'مقاومة', '', 'مفتاح'],
          'correctOptions': [1],
          ...over,
        });
    SheetAnswer of(Map<String, dynamic> a, [ExamFileQuestion? q]) =>
        SheetAnswer(
          number: 1,
          question: q,
          answer: ResultAnswer.fromJson({
            'questionId': ids[0],
            'photoIds': <String>[],
            ...a,
          }),
        );

    test('the words of an option; its letter when there are none', () {
      final q = question(const {});
      expect(of({'selectedOption': 0}, q).given, 'بطارية');
      expect(of({'selectedOption': 0}, q).right, 'مقاومة');
      expect(of({'selectedOption': 2}, q).given, 'الاختيار ج');
      expect(of({'selectedOption': 3}).given, 'الاختيار د');
      expect(of({'selectedOption': 3}).right, isNull);
    });

    test('numbers, paper marks, words and photos', () {
      final q = question(const {
        'type': 'numeric',
        'options': null,
        'correctOptions': null,
        'acceptedAnswers': ['1/2', '0.5'],
      });
      expect(of({'numericAnswer': '7'}, q).given, '7');
      expect(of({'numericAnswer': '7'}, q).right, '1/2');
      expect(
        of({'numericMarkedCorrect': true}, q).given,
        'الناتج صح في الورقة',
      );
      expect(of({'textAnswer': 'لأن'}).given, 'لأن');
      expect(
        of({
          'photoIds': ['p'],
        }).given,
        'الإجابة في الصور',
      );
      expect(of({'awardedMarks': '2.00'}).given, 'الإجابة في الورقة');
    });
  });
}
