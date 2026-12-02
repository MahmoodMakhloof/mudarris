import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

import '../support/doc_json.dart';

/// Built by tool/gen_question_file_fixture.mjs with the API's own canonicalJson.
final generated = (fixture('question_file.json') as Map)
    .cast<String, dynamic>();
String body(String set) => (generated[set] as Map)['body'] as String;
String hashOf(String set) => (generated[set] as Map)['hash'] as String;

void main() {
  test('a hand-built questions file verifies against the API hash', () {
    final f = ExamQuestionFile.parse(
      body('questions'),
      expectedHash: hashOf('questions'),
    );
    expect(f.hash, hashOf('questions'));
    expect(f.computedHash, hashOf('questions'));
    expect(f.set, ExamFileSet.questions);
    expect(f.examId, '0193a1b2-0000-7000-8000-00000000e001');
    expect(f.questions.map((q) => q.position), [0, 1, 2, 3]);
    final mcq = f.questions.first;
    expect(mcq.type, QuestionType.mcq);
    expect(mcq.marks, const Marks(100));
    expect(mcq.options, ['4', '6', '7', '9']);
    expect(mcq.optionsAr, ['٤', '٦', '٧', '٩']);
    expect(mcq.correctOptions, [2]);
    expect(f.questions[1].acceptedAnswers, ['0.75', '3/4']);
    expect(f.questions[1].difficulty, isNull);
    expect(f.questions[3].cancelled, isTrue);
    expect(f.imageIds, {
      '0193a1b2-0000-7000-8000-00000000a001',
      '0193a1b2-0000-7000-8000-00000000a003',
      '0193a1b2-0000-7000-8000-00000000a002',
    });
  });

  test('the essays file has only essays and no key fields', () {
    final f = ExamQuestionFile.parse(
      body('essays'),
      expectedHash: hashOf('essays'),
    );
    expect(f.set, ExamFileSet.essays);
    expect(f.questions.single.type, QuestionType.essay);
    expect(f.questions.single.raw.containsKey('correctOptions'), isFalse);
    expect(f.questions.single.correctOptions, isNull);
  });

  test(
    'the hash covers the parsed JSON, not the byte layout (key order is irrelevant)',
    () {
      final decoded = jsonDecode(body('questions')) as Map<String, dynamic>;
      final shuffled = jsonEncode({
        'questions': decoded['questions'],
        'hash': decoded['hash'],
        'set': decoded['set'],
        'examId': decoded['examId'],
      });
      expect(
        ExamQuestionFile.parse(
          shuffled,
          expectedHash: hashOf('questions'),
        ).hash,
        hashOf('questions'),
      );
    },
  );

  test('tampering, a wrong expected hash or a lying embedded hash all fail', () {
    final tampered = body(
      'questions',
    ).replaceFirst('"marks":"1.00"', '"marks":"9.00"');
    expect(
      () => ExamQuestionFile.parse(tampered, expectedHash: hashOf('questions')),
      throwsA(isA<ExamFileHashMismatch>()),
    );
    expect(
      () => ExamQuestionFile.parse(
        body('questions'),
        expectedHash: hashOf('essays'),
      ),
      throwsA(
        isA<ExamFileHashMismatch>()
            .having((e) => e.expected, 'expected', hashOf('essays'))
            .having((e) => e.actual, 'actual', hashOf('questions')),
      ),
    );
    // Without an expected hash the file must still match its own embedded hash.
    expect(
      () => ExamQuestionFile.parse(tampered),
      throwsA(isA<ExamFileHashMismatch>()),
    );
  });

  test(
    'toFrozen feeds studentQuestionSet (null difficulty -> medium, null optionCount -> 0)',
    () {
      final f = ExamQuestionFile.parse(body('questions'));
      final frozen = f.toFrozen();
      expect(frozen.map((q) => q.id), f.questions.map((q) => q.id));
      expect(frozen[1].difficulty, 'medium');
      expect(frozen[1].optionCount, 0);
      expect(frozen[1].type, 'numeric');
      expect(frozen[3].optionsInImage, isTrue);
      final set = studentQuestionSet(
        settings: const ExamSettings(
          examId: '0193a1b2-0000-7000-8000-00000000e001',
          shuffleQuestions: true,
          shuffleOptions: true,
        ),
        questions: frozen,
        studentId: '0193a1b2-0000-7000-8000-000000000101',
        attempt: 0,
      );
      expect(set.bonusIds, ['2a7c9e10-4b5d-5f60-9172-83a4b5c6d7e8']);
      expect(set.questionIds.last, '6c3e1f52-9d0a-5b7e-8f41-2a6d9c0b1e73');
    },
  );

  test('the SYNC_PROTOCOL.md file-body example parses', () {
    final doc = docJsonMap('SYNC_PROTOCOL.md', 'File body (canonical JSON');
    final f = ExamQuestionFile.fromJson(doc);
    expect(f.set, ExamFileSet.questions);
    expect(f.questions.single.optionCount, 4);
    expect(f.questions.single.marks, const Marks(100));
    expect(f.hashMatches, isFalse); // the example's hash is a placeholder
  });
}
