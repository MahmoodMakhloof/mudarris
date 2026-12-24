import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/marks_input.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/fake_exams.dart';
import '../../support/fake_results.dart';
import '../../support/ffi_db_opener.dart';

const _exam = resExamId;
const _s1 = resStudent1;
const _s2 = resStudent2;
const _q1 = resQ1;
const _q2 = resQ2;

void main() {
  late Database db;
  late Outbox outbox;
  late ExamResultsRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = ExamResultsRepository(db: db, outbox: outbox);
  });
  tearDown(() => db.close());

  Future<void> seed(Map<String, dynamic> data, {bool pending = false}) async {
    final spec = feedTableFor('exam_results')!;
    await db.insert(
      spec.table,
      spec.toRow(
        data['id'] as String,
        data,
        pending: pending,
        pendingCommandId: pending ? 'old-command' : null,
      ),
    );
  }

  Future<Map<String, dynamic>> lastPayload() async =>
      (await outbox.pending()).last.payloadMap;

  /// The payload as the strict server schema (the package fake) sees it.
  Future<void> expectStrictSchema() async {
    for (final e in await outbox.pending()) {
      expect(
        () => kFakeCommandSchemas[e.type]!(e.payloadMap, 'payload'),
        returnsNormally,
        reason: e.type,
      );
    }
  }

  Future<Map<String, dynamic>> stored(String studentId) async {
    final spec = feedTableFor('exam_results')!;
    final rows = await db.query(
      spec.table,
      where: 'id = ?',
      whereArgs: [examResultId(_exam, studentId)],
    );
    return spec.decodeData(rows.single);
  }

  Future<Map<String, Object?>> storedRow(String studentId) async =>
      (await db.query(
        'exam_results',
        where: 'id = ?',
        whereArgs: [examResultId(_exam, studentId)],
      )).single;

  group('marks input', () {
    test('Arabic-Indic digits and ٫ normalise, never through double', () {
      expect(parseMarksInput('٧٫٥')!.toWire(), '7.50');
      expect(parseMarksInput('۷.۲۵')!.toWire(), '7.25');
      expect(parseMarksInput(' 9999.99 ')!.toWire(), '9999.99');
      expect(parseMarksInput('0.1')!.hundredths, 10);
      expect(parseMarksInput('5')!.toWire(), '5.00');
    });

    test('refuses what the API refuses', () {
      for (final bad in [
        '',
        ' ',
        '-1',
        '+1',
        '1.234',
        '10000',
        '1e3',
        '1,5',
        '١٬٥',
        '.5',
        '5.',
        'abc',
        '1 2',
      ]) {
        expect(parseMarksInput(bad), isNull, reason: '"$bad"');
      }
      expect(parseMarksInput(null), isNull);
    });
  });

  group('specs', () {
    test('registered with Arabic labels and the server permissions', () {
      const perms = {
        'essay.grade': 'grade_exams',
        'exam_result.set_bonus': 'grade_exams',
        'exam_result.record_paper': 'grade_exams',
        'exam_result.approve': 'create_exams',
      };
      for (final e in perms.entries) {
        expect(kCommandSpecs[e.key]!.labelAr, isNotEmpty, reason: e.key);
        expect(kCommandSpecs[e.key]!.permission, e.value, reason: e.key);
      }
    });
  });

  group('essay.grade', () {
    test('٧٫٥ is sent as "7.50"', () async {
      await seed(resultJson(_s1));
      await repo.gradeEssay(
        examId: _exam,
        studentId: _s1,
        questionId: _q1,
        marksText: '٧٫٥',
        questionMarks: const Marks(1000),
      );
      final p = await lastPayload();
      expect(p, {
        'examId': _exam,
        'studentId': _s1,
        'questionId': _q1,
        'marks': '7.50',
      });
      await expectStrictSchema();
    });

    test(
      'a note is sent, a blank note is not; zero is a valid grade',
      () async {
        await repo.gradeEssay(
          examId: _exam,
          studentId: _s1,
          questionId: _q1,
          marksText: '0',
          questionMarks: const Marks(500),
          feedback: '  أحسنت  ',
        );
        expect((await lastPayload())['marks'], '0.00');
        expect((await lastPayload())['feedback'], 'أحسنت');
        await repo.gradeEssay(
          examId: _exam,
          studentId: _s1,
          questionId: _q1,
          marksText: '1',
          questionMarks: const Marks(500),
          feedback: '   ',
        );
        expect((await lastPayload()).containsKey('feedback'), isFalse);
        await expectStrictSchema();
      },
    );

    test('marks above the question are refused before enqueueing', () async {
      Future<void> grade(String m) => repo.gradeEssay(
        examId: _exam,
        studentId: _s1,
        questionId: _q1,
        marksText: m,
        questionMarks: const Marks(1000),
      );
      await grade('10'); // equal is fine
      await expectLater(
        grade('10.01'),
        throwsA(
          isA<ExamResultInputError>().having(
            (e) => e.code,
            'code',
            'marks_exceed_question',
          ),
        ),
      );
      await expectLater(grade('١١'), throwsA(isA<ExamResultInputError>()));
      await expectLater(
        grade('abc'),
        throwsA(
          isA<ExamResultInputError>().having(
            (e) => e.code,
            'code',
            'validation_failed',
          ),
        ),
      );
      await expectLater(grade('-1'), throwsA(isA<ExamResultInputError>()));
      expect(await outbox.pending(), hasLength(1));
    });

    test('ids must be uuids and the note at most 1000 characters', () async {
      await expectLater(
        repo.gradeEssay(
          examId: 'x',
          studentId: _s1,
          questionId: _q1,
          marksText: '1',
          questionMarks: const Marks(500),
        ),
        throwsArgumentError,
      );
      await expectLater(
        repo.gradeEssay(
          examId: _exam,
          studentId: _s1,
          questionId: _q1,
          marksText: '1',
          questionMarks: const Marks(500),
          feedback: 'ا' * 1001,
        ),
        throwsA(isA<ExamResultInputError>()),
      );
      expect(await outbox.pending(), isEmpty);
    });

    test('projection: the answer, the counts and the totals follow', () async {
      await seed(resultJson(_s1));
      await repo.gradeEssay(
        examId: _exam,
        studentId: _s1,
        questionId: _q1,
        marksText: '3.5',
        questionMarks: const Marks(500),
        feedback: 'جيد',
      );
      final d = await stored(_s1);
      final a = (d['answers'] as List).first as Map;
      expect(a['awardedMarks'], '3.50');
      expect(a['feedback'], 'جيد');
      expect(d['essaysGraded'], 1);
      expect(d['essayScore'], '3.50');
      expect(d['score'], '7.50');
      expect(d['effectiveScore'], '7.50');
      expect(d['percentage'], '75.00');
      // Regrading the same question replaces, not adds.
      await repo.gradeEssay(
        examId: _exam,
        studentId: _s1,
        questionId: _q1,
        marksText: '5',
        questionMarks: const Marks(500),
      );
      final e = await stored(_s1);
      expect(e['essaysGraded'], 1);
      expect(e['essayScore'], '5.00');
      expect(e['effectiveScore'], '9.00');
      expect(e['percentage'], '90.00');
    });

    test('projection: the effective score is capped at the total', () async {
      await seed(resultJson(_s1, autoScore: '9.00', total: '10.00'));
      await repo.gradeEssay(
        examId: _exam,
        studentId: _s1,
        questionId: _q1,
        marksText: '5',
        questionMarks: const Marks(500),
      );
      final d = await stored(_s1);
      expect(d['score'], '14.00');
      expect(d['effectiveScore'], '10.00');
      expect(d['percentage'], '100.00');
    });

    test(
      'projection is idempotent: re-running the command changes nothing',
      () async {
        await seed(resultJson(_s1));
        await repo.gradeEssay(
          examId: _exam,
          studentId: _s1,
          questionId: _q1,
          marksText: '3.5',
          questionMarks: const Marks(500),
        );
        final once = await storedRow(_s1);
        final cmd = (await outbox.pending()).single;
        await db.transaction(
          (tx) => kCommandSpecs['essay.grade']!.applyLocal(
            tx,
            cmd.payloadMap,
            cmd.commandId,
          ),
        );
        await db.transaction(
          (tx) => kCommandSpecs['essay.grade']!.applyLocal(
            tx,
            cmd.payloadMap,
            cmd.commandId,
          ),
        );
        expect(await storedRow(_s1), once);
      },
    );

    test('projection: no result row means no row (never invented)', () async {
      await repo.gradeEssay(
        examId: _exam,
        studentId: _s1,
        questionId: _q1,
        marksText: '3',
        questionMarks: const Marks(500),
      );
      expect(await db.query('exam_results'), isEmpty);
    });

    test('projection: a pending row follows the latest command id, an '
        'authoritative row keeps its marker', () async {
      await seed(resultJson(_s1), pending: true);
      await seed(resultJson(_s2));
      for (final s in [_s1, _s2]) {
        await repo.gradeEssay(
          examId: _exam,
          studentId: s,
          questionId: _q1,
          marksText: '1',
          questionMarks: const Marks(500),
        );
      }
      final pend = await outbox.pending();
      final r1 = await storedRow(_s1);
      expect(r1[kPendingColumn], 1);
      expect(r1[kPendingCommandColumn], pend.first.commandId);
      final r2 = await storedRow(_s2);
      expect(r2[kPendingColumn], 0);
      expect(r2[kPendingCommandColumn], isNull);
    });
  });

  group('exam_result.set_bonus', () {
    test(
      '٢٫٥ is sent as "2.50"; negative and malformed are refused (R9)',
      () async {
        await seed(resultJson(_s1));
        await repo.setBonus(_exam, _s1, '٢٫٥');
        expect(await lastPayload(), {
          'examId': _exam,
          'studentId': _s1,
          'bonus': '2.50',
        });
        await expectStrictSchema();
        for (final bad in ['-1', '-٠٫٥', '', 'x', '1.234']) {
          await expectLater(
            repo.setBonus(_exam, _s1, bad),
            throwsA(isA<ExamResultInputError>()),
            reason: bad,
          );
        }
        await expectLater(
          repo.setBonus(_exam, _s1, '-1'),
          throwsA(
            isA<ExamResultInputError>().having(
              (e) => e.messageAr,
              'messageAr',
              contains('بالسالب'),
            ),
          ),
        );
        expect(await outbox.pending(), hasLength(1));
      },
    );

    test('projection recomputes the totals and is idempotent', () async {
      await seed(resultJson(_s1, autoScore: '8.00'));
      await repo.setBonus(_exam, _s1, '1.5');
      final d = await stored(_s1);
      expect(d['manualBonus'], '1.50');
      expect(d['bonus'], '1.50');
      expect(d['effectiveScore'], '9.50');
      expect(d['percentage'], '95.00');
      final once = await storedRow(_s1);
      final cmd = (await outbox.pending()).single;
      await db.transaction(
        (tx) => kCommandSpecs['exam_result.set_bonus']!.applyLocal(
          tx,
          cmd.payloadMap,
          cmd.commandId,
        ),
      );
      expect(await storedRow(_s1), once);
      await repo.setBonus(_exam, _s1, '5');
      expect((await stored(_s1))['effectiveScore'], '10.00');
    });
  });

  group('exam_result.approve', () {
    test('distinct ids, at most 200 per command', () async {
      final ids = [
        for (var i = 0; i < 450; i++)
          '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
      ];
      await repo.approve(_exam, [...ids, ids.first]);
      final cmds = await outbox.pending();
      expect(cmds.map((c) => (c.payloadMap['studentIds'] as List).length), [
        200,
        200,
        50,
      ]);
      await expectStrictSchema();
      await expectLater(repo.approve(_exam, []), throwsArgumentError);
      await expectLater(repo.approve(_exam, ['nope']), throwsArgumentError);
    });

    test(
      'projection approves only fully graded essay results, idempotently',
      () async {
        await seed(resultJson(_s1, essaysGraded: 2, essayScore: '6.00'));
        await seed(resultJson(_s2, essaysGraded: 1));
        await repo.approve(_exam, [_s1, _s2]);
        final a = await stored(_s1);
        final b = await stored(_s2);
        expect(a['essayState'], 'approved');
        expect(a['approvedAt'], isNotNull);
        expect(b['essayState'], 'pending');
        expect(b['approvedAt'], isNull);
        final once = await storedRow(_s1);
        final cmd = (await outbox.pending()).single;
        await db.transaction(
          (tx) => kCommandSpecs['exam_result.approve']!.applyLocal(
            tx,
            cmd.payloadMap,
            cmd.commandId,
          ),
        );
        expect(await storedRow(_s1), once);
      },
    );
  });

  group('exam_result.approve without essays (follow-up a)', () {
    test('a result with no essays is approved (the server does)', () async {
      await seed(
        resultJson(_s1, essaysTotal: 0, essaysGraded: 0, essayState: 'none'),
      );
      await repo.approve(_exam, [_s1]);
      final a = await stored(_s1);
      expect(a['approvedAt'], isNotNull);
      expect(a['essayState'], 'none');
      final once = await storedRow(_s1);
      final cmd = (await outbox.pending()).single;
      await db.transaction(
        (tx) => kCommandSpecs['exam_result.approve']!.applyLocal(
          tx,
          cmd.payloadMap,
          cmd.commandId,
        ),
      );
      expect(await storedRow(_s1), once);
    });
  });

  group('exam_result.record_paper pending score (follow-up b)', () {
    test(
      'a typed score on a new pending paper row is its effective score',
      () async {
        await repo.recordPaper(
          examId: _exam,
          studentId: _s1,
          answers: const [],
          overrideScoreText: '٧٫٥',
          totalMarks: const Marks(1000),
          setHasEssays: false,
        );
        final r = await stored(_s1);
        expect(r['score'], '7.50');
        expect(r['effectiveScore'], '7.50');
      },
    );

    test(
      'marks written by hand know their total before the server does',
      () async {
        final spec = feedTableFor('exams')!;
        await db.insert(
          spec.table,
          spec.toRow(_exam, {
            ...examJson(_exam, kind: 'paper'),
            'questionCount': 0,
            'paperTotal': '20.00',
          }),
        );
        await repo.recordPaper(
          examId: _exam,
          studentId: _s1,
          answers: const [],
          overrideScoreText: '17.5',
          totalMarks: const Marks(2000),
          setHasEssays: false,
        );
        final r = (await repo.watchOne(_exam, _s1).first)!.row;
        expect(r.totalMarks, const Marks(2000));
        expect(r.effectiveScore, const Marks(1750));
        expect(r.percentage, const Marks(8750));
      },
    );
  });

  group('exam_result.record_paper', () {
    Future<void> record({
      String? override,
      int total = 1000,
      bool essays = false,
      List<PaperAnswer>? answers,
      String student = _s1,
    }) => repo.recordPaper(
      examId: _exam,
      studentId: student,
      answers:
          answers ??
          const [
            PaperAnswer(_q1, selectedOption: 2),
            PaperAnswer(_q2, numericMarkedCorrect: true),
          ],
      overrideScoreText: override,
      totalMarks: Marks(total),
      setHasEssays: essays,
    );

    test('sends only the paper keys; blank answers are left out', () async {
      await record(
        answers: const [
          PaperAnswer(_q1, selectedOption: 0),
          PaperAnswer(_q2),
          PaperAnswer(
            '00000000-0000-4000-8000-0000000000c3',
            numericMarkedCorrect: false,
          ),
        ],
      );
      final p = await lastPayload();
      expect(p.keys.toSet(), {'examId', 'studentId', 'answers'});
      expect(p['answers'], [
        {'questionId': _q1, 'selectedOption': 0},
        {
          'questionId': '00000000-0000-4000-8000-0000000000c3',
          'numericMarkedCorrect': false,
        },
      ]);
      await expectStrictSchema();
    });

    test('overrideScore: Arabic digits, exactly the total is fine, above is '
        'marks_exceed_exam (R7)', () async {
      await record(override: '١٠', answers: const []);
      expect((await lastPayload())['overrideScore'], '10.00');
      await expectStrictSchema();
      await expectLater(
        record(override: '10.01', answers: const []),
        throwsA(
          isA<ExamResultInputError>().having(
            (e) => e.code,
            'code',
            'marks_exceed_exam',
          ),
        ),
      );
      await expectLater(
        record(override: '-1'),
        throwsA(isA<ExamResultInputError>()),
      );
      expect(await outbox.pending(), hasLength(1));
    });

    test('a typed score with essays in the set is refused', () async {
      await expectLater(
        record(override: '5', essays: true),
        throwsA(
          isA<ExamResultInputError>().having(
            (e) => e.code,
            'code',
            'typed_score_with_essays',
          ),
        ),
      );
      // Marking answers without a typed score is fine with essays.
      await record(essays: true);
      expect(await outbox.pending(), hasLength(1));
    });

    test('duplicate questions and an option beyond 5 are refused', () async {
      await expectLater(
        record(
          answers: const [
            PaperAnswer(_q1, selectedOption: 1),
            PaperAnswer(_q1, selectedOption: 2),
          ],
        ),
        throwsArgumentError,
      );
      await expectLater(
        record(answers: const [PaperAnswer(_q1, selectedOption: 6)]),
        throwsArgumentError,
      );
      expect(await outbox.pending(), isEmpty);
    });

    test('keeps a local copy of what was typed (R13)', () async {
      await record(override: '4');
      final copy = (await repo.paperCopy(_exam, _s1))!;
      expect(copy.overrideScore, '4.00');
      expect(copy.answers.map((a) => a.questionId), [_q1, _q2]);
      expect(copy.answers.first.selectedOption, 2);
      expect(copy.answers.last.numericMarkedCorrect, isTrue);
      expect(await repo.paperCopy(_exam, _s2), isNull);
      // A refused entry does not overwrite the copy.
      await expectLater(
        record(override: '99'),
        throwsA(isA<ExamResultInputError>()),
      );
      expect((await repo.paperCopy(_exam, _s1))!.overrideScore, '4.00');
    });

    test(
      'projection: a new student gets one pending row, never a duplicate',
      () async {
        await record(override: '4');
        await record(override: '6');
        final rows = await db.query('exam_results');
        expect(rows, hasLength(1));
        expect(rows.single['id'], examResultId(_exam, _s1));
        expect(rows.single[kPendingColumn], 1);
        expect(
          rows.single[kPendingCommandColumn],
          (await outbox.pending()).last.commandId,
        );
        final d = await stored(_s1);
        expect(d['source'], 'paper');
        expect(d['status'], 'submitted');
        expect(d['score'], '6.00');
        // The row decodes like any feed row.
        expect(() => ExamResultRow.fromJson(d), returnsNormally);
        final entry = (await repo.watchOne(_exam, _s1).first)!;
        expect(entry.pending, isTrue);
        expect(entry.row.source, ResultSource.paper);
      },
    );

    test('projection: an authoritative paper result is updated in place and '
        'stays authoritative; an online one is left alone', () async {
      await seed(resultJson(_s1, source: 'paper', autoScore: '2.00'));
      await seed(resultJson(_s2, source: 'online', autoScore: '4.00'));
      await record(override: '7');
      await record(override: '7', student: _s2);
      final a = await storedRow(_s1);
      expect(a[kPendingColumn], 0);
      final da = await stored(_s1);
      expect(da['score'], '7.00');
      expect(da['effectiveScore'], '7.00');
      expect(da['percentage'], '70.00');
      final db2 = await stored(_s2);
      expect(db2['source'], 'online');
      expect(db2['score'], '4.00');
      expect(await db.query('exam_results'), hasLength(2));
    });

    test('projection is idempotent', () async {
      await seed(resultJson(_s1, source: 'paper'));
      await record(override: '7');
      final once = await storedRow(_s1);
      final cmd = (await outbox.pending()).single;
      for (var i = 0; i < 2; i++) {
        await db.transaction(
          (tx) => kCommandSpecs['exam_result.record_paper']!.applyLocal(
            tx,
            cmd.payloadMap,
            cmd.commandId,
          ),
        );
      }
      expect(await storedRow(_s1), once);
    });
  });

  group('reads', () {
    test('watchForExam and watchForStudent filter by index column', () async {
      await seed(resultJson(_s1));
      await seed(resultJson(_s2));
      expect((await repo.watchForExam(_exam).first).length, 2);
      expect((await repo.watchForExam('other').first), isEmpty);
      final mine = await repo.watchForStudent(_s1).first;
      expect(mine.single.row.studentId, _s1);
    });

    test('summary needs the network layer', () async {
      expect(() => repo.summary(_exam), throwsStateError);
    });
  });

  test('the stored row survives a JSON round trip', () async {
    await seed(resultJson(_s1));
    final row = (await db.query('exam_results')).single;
    expect(jsonDecode(row['data']! as String), isA<Map<String, dynamic>>());
  });
}
