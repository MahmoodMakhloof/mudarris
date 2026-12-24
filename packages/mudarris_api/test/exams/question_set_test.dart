import 'dart:convert';
import 'dart:io';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

const _fixture = 'test/fixtures/question-set.vectors.json';
const _apiCopy = '../../apps/api/src/exams/question-set.vectors.json';

void main() {
  final vectors =
      jsonDecode(File(_fixture).readAsStringSync()) as Map<String, dynamic>;
  final cases = (vectors['cases'] as List).cast<Map<String, dynamic>>();

  test('fixture is algorithm version 1 with 21 cases', () {
    expect(vectors['algorithmVersion'], 1);
    expect(questionSetAlgorithmVersion, vectors['algorithmVersion']);
    expect(cases, hasLength(21));
  });

  group('golden vectors', () {
    for (final c in cases) {
      test(c['name'] as String, () {
        final settings = ExamSettings.fromJson(
          c['settings'] as Map<String, dynamic>,
        );
        final questions = (c['questions'] as List)
            .map((q) => FrozenQuestion.fromJson(q as Map<String, dynamic>))
            .toList();
        final out = studentQuestionSet(
          settings: settings,
          questions: questions,
          studentId: c['studentId'] as String,
          attempt: c['attempt'] as int,
        );
        final expected = c['expected'] as Map<String, dynamic>;
        expect(out.questionIds, expected['questionIds']);
        expect(out.bonusIds, expected['bonusIds']);
        // Compared as maps: key order does not matter.
        expect(
          out.optionOrder,
          equals(
            (expected['optionOrder'] as Map<String, dynamic>).map(
              (k, v) => MapEntry(k, (v as List).cast<int>()),
            ),
          ),
        );
        expect(out.modelNumber, expected['modelNumber']);
      });
    }
  });

  test('printed models are the same as the API makes them', () {
    final seeds = (vectors['paperModelSeeds'] as List)
        .cast<Map<String, dynamic>>();
    expect(seeds, isNotEmpty);
    for (final s in seeds) {
      expect(
        paperModelSeed(s['examId'] as String, s['model'] as int),
        s['seed'],
      );
    }
  });

  test('models need the same questions for everybody', () {
    FrozenQuestion q(int n, {String type = 'mcq', bool bonus = false}) =>
        FrozenQuestion(
          id: '$n',
          position: n,
          type: type,
          isBonus: bonus,
          difficulty: 'easy',
          optionsInImage: false,
          optionCount: 4,
        );
    bool same({int? n, int? m, List<String> bonusFor = const []}) =>
        sameQuestionsForAll(
          ExamSettings(
            examId: 'e',
            shuffleQuestions: true,
            shuffleOptions: true,
            questionsPerStudent: n,
            essaysPerStudent: m,
            bonusStudentIds: bonusFor,
          ),
          [q(1), q(2), q(3), q(4, type: 'essay'), q(5, bonus: true)],
        );
    expect(same(), isTrue);
    expect(same(n: 3, m: 1), isTrue);
    expect(same(n: 2), isFalse);
    expect(same(m: 0), isFalse);
    expect(same(bonusFor: ['s']), isFalse);
  });

  test(
    'fixture is identical to the API copy',
    () {
      expect(
        File(_fixture).readAsBytesSync(),
        File(_apiCopy).readAsBytesSync(),
      );
    },
    skip: File(_apiCopy).existsSync()
        ? false
        : 'API source not present ($_apiCopy)',
  );

  test('upper- and lowercase inputs give identical output (R3)', () {
    final c = cases.first;
    final questions = (c['questions'] as List)
        .map((q) => FrozenQuestion.fromJson(q as Map<String, dynamic>))
        .toList();
    final settings = ExamSettings.fromJson(
      c['settings'] as Map<String, dynamic>,
    );
    QuestionSet run(bool upper) => studentQuestionSet(
      settings: ExamSettings(
        examId: upper ? settings.examId.toUpperCase() : settings.examId,
        shuffleQuestions: true,
        shuffleOptions: true,
        questionsPerStudent: 5,
        essaysPerStudent: 1,
        smartStudents: const [],
        bonusStudentIds: const [],
      ),
      questions: [
        for (final q in questions)
          FrozenQuestion(
            id: upper ? q.id.toUpperCase() : q.id,
            position: q.position,
            type: q.type,
            isBonus: q.isBonus,
            difficulty: q.difficulty,
            optionsInImage: q.optionsInImage,
            optionCount: q.optionCount,
          ),
      ],
      studentId: upper
          ? (c['studentId'] as String).toUpperCase()
          : c['studentId'] as String,
      attempt: 3,
    );
    final a = run(false);
    final b = run(true);
    expect(b.questionIds, a.questionIds);
    expect(b.bonusIds, a.bonusIds);
    expect(b.optionOrder, a.optionOrder);
    expect(b.modelNumber, a.modelNumber);
    expect(a.questionIds.every((id) => id == id.toLowerCase()), isTrue);
  });
}
