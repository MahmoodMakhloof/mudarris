import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/groups_specs.dart';
import 'package:mudarris_teacher/data/repos/question_bank_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/ffi_db_opener.dart';

const _l1 = '00000000-0000-4000-8000-0000000000a1';
const _l2 = '00000000-0000-4000-8000-0000000000a2';
const _q1 = '00000000-0000-4000-8000-0000000000b1';

const _lessonKeys = {
  'id',
  'subject',
  'stage',
  'gradeYear',
  'term',
  'name',
  'sortOrder',
};
const _questionKeys = {
  'id',
  'subject',
  'stage',
  'type',
  'difficulty',
  'gradeYear',
  'term',
  'lessonId',
  'text',
  'textAr',
  'imageId',
  'optionCount',
  'options',
  'optionsAr',
  'optionsInImage',
  'correctOptions',
  'acceptedAnswers',
  'explanation',
  'explanationImageId',
  'tags',
  'defaultMarks',
};

Map<String, dynamic> feedLesson(
  String id, {
  String name = 'الفصل الأول',
  String? grade = '3rd_secondary',
}) => {
  'id': id,
  'subject': 'math',
  'stage': 'secondary',
  'gradeYear': grade,
  'term': 'term1',
  'name': name,
  'sortOrder': 0,
};

Map<String, dynamic> feedQuestion(
  String id, {
  String? lessonId,
  String text = 'ما ناتج 2+2؟',
  String? deletedAt,
}) => {
  'id': id,
  'subject': 'math',
  'stage': 'secondary',
  'gradeYear': '3rd_secondary',
  'term': 'term1',
  'lessonId': lessonId,
  'type': 'mcq',
  'text': text,
  'textAr': null,
  'imageId': null,
  'optionCount': 4,
  'options': ['1', '2', '3', '4'],
  'optionsAr': null,
  'optionsInImage': false,
  'correctOptions': [3],
  'acceptedAnswers': null,
  'explanation': null,
  'explanationImageId': null,
  'difficulty': 'easy',
  'tags': <String>[],
  'defaultMarks': '1.00',
  'timesUsed': 0,
  'deletedAt': deletedAt,
  'updatedAt': '2026-12-01T10:00:00.000Z',
};

QuestionDraft mcq({
  List<String>? options,
  List<int> correct = const [2, 0],
  String? lessonId,
  String? text = 'اختر الإجابة',
  bool optionsInImage = false,
}) => QuestionDraft(
  subject: 'math',
  stage: 'secondary',
  gradeYear: '3rd_secondary',
  term: 'term1',
  lessonId: lessonId,
  type: 'mcq',
  difficulty: 'medium',
  text: text,
  options: options ?? const ['a', 'b', 'c', 'd'],
  correctOptions: correct,
  optionsInImage: optionsInImage,
);

QuestionDraft numeric(List<String> accepted) => QuestionDraft(
  subject: 'math',
  stage: 'secondary',
  type: 'numeric',
  difficulty: 'hard',
  text: 'كم؟',
  acceptedAnswers: accepted,
);

void main() {
  late Database db;
  late Outbox outbox;
  late QuestionBankRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = QuestionBankRepository(db: db, outbox: outbox);
  });
  tearDown(() => db.close());

  Future<void> seed(String entity, Map<String, dynamic> data) async {
    final spec = feedTableFor(entity)!;
    await db.insert(spec.table, spec.toRow(data['id'] as String, data));
  }

  Future<Map<String, dynamic>> lastPayload() async =>
      (await outbox.pending()).last.payloadMap;

  Future<List<String>> types() async => [
    for (final e in await outbox.pending()) e.type,
  ];

  group('specs', () {
    test('registered with Arabic labels and create_exams', () {
      for (final t in [
        'lesson.create',
        'lesson.patch',
        'question.create',
        'question.patch',
      ]) {
        expect(kCommandSpecs[t]!.labelAr, isNotEmpty, reason: t);
        expect(kCommandSpecs[t]!.permission, 'create_exams', reason: t);
      }
      expect(kCommandSpecs['lesson.create']!.onResult, isNotNull);
    });

    test(
      'entity.delete stays registered once, with lesson and question handlers',
      () {
        expect(
          entityDeleteHandlers.keys,
          containsAll(['group', 'student', 'lesson', 'question']),
        );
        expect(kCommandSpecs['entity.delete']!.labelAr, 'حذف');
      },
    );
  });

  group('question.create payloads', () {
    test(
      'an MCQ with 4 options and correct [2, 0] enqueues correctOptions [2, 0]',
      () async {
        await repo.createQuestion(mcq());
        final p = await lastPayload();
        expect(p['correctOptions'], [2, 0]);
        expect(p['optionCount'], 4);
        expect(p['options'], ['a', 'b', 'c', 'd']);
        expect(p['type'], 'mcq');
        expect(p['difficulty'], 'medium');
        expect(_questionKeys.containsAll(p.keys), isTrue, reason: '${p.keys}');
        expect(p.containsKey('acceptedAnswers'), isFalse);
        expect(await types(), ['question.create']);
      },
    );

    test('options in an image: the options may be left out', () async {
      await repo.createQuestion(
        mcq(
          options: const [],
          optionsInImage: true,
          correct: const [1],
        ).copyWith(optionCount: 3),
      );
      final p = await lastPayload();
      expect(p['optionsInImage'], isTrue);
      expect(p.containsKey('options'), isFalse);
      expect(p['optionCount'], 3);
    });

    test('numeric carries acceptedAnswers and no option fields', () async {
      await repo.createQuestion(numeric([' ٣٫٥ ', '7/2']));
      final p = await lastPayload();
      expect(p['acceptedAnswers'], ['٣٫٥', '7/2']);
      expect(p.containsKey('options'), isFalse);
      expect(p.containsKey('correctOptions'), isFalse);
      expect(p.containsKey('optionCount'), isFalse);
    });

    test('essay carries neither', () async {
      await repo.createQuestion(
        const QuestionDraft(
          subject: 'math',
          stage: 'secondary',
          type: 'essay',
          difficulty: 'easy',
          text: 'اشرح',
        ),
      );
      final p = await lastPayload();
      expect(p['type'], 'essay');
      for (final k in ['options', 'correctOptions', 'acceptedAnswers']) {
        expect(p.containsKey(k), isFalse, reason: k);
      }
    });

    test('marks, tags, explanation and lesson are carried', () async {
      await seed('lessons', feedLesson(_l1));
      await repo.createQuestion(
        mcq(lessonId: _l1).copyWith(
          defaultMarks: const Marks(250),
          tags: const ['جبر', 'مراجعة'],
          explanation: 'لأن كذا',
        ),
      );
      final p = await lastPayload();
      expect(p['defaultMarks'], '2.50');
      expect(p['tags'], ['جبر', 'مراجعة']);
      expect(p['explanation'], 'لأن كذا');
      expect(p['lessonId'], _l1);
    });

    final bad = <String, QuestionDraft Function()>{
      'correct out of range': () => mcq(correct: const [4]),
      'correct duplicated': () => mcq(correct: const [1, 1]),
      'correct empty': () => mcq(correct: const []),
      'correct negative': () => mcq(correct: const [-1]),
      'blank option without optionsInImage': () =>
          mcq(options: const ['a', '', 'c', 'd']),
      'option over 500': () => mcq(options: ['a', 'b', 'c', 'x' * 501]),
      'one option': () => mcq(options: const ['a'], correct: const [0]),
      'seven options': () =>
          mcq(options: List.filled(7, 'x'), correct: const [0]),
      'text over 5000': () => mcq(text: 'x' * 5001),
      'no text and no image': () => mcq(text: null),
      'numeric without answers': () => numeric(const []),
      'numeric word': () => numeric(const ['abc']),
      'numeric zero denominator': () => numeric(const ['1/0']),
      'numeric 11 answers': () => numeric([for (var i = 0; i < 11; i++) '$i']),
      'numeric answer over 40': () => numeric(['1' * 41]),
      'grade of another stage': () => mcq().copyWith(gradeYear: '1st_primary'),
      'unknown difficulty': () => mcq().copyWith(difficulty: 'extreme'),
      'unknown type': () => mcq().copyWith(type: 'tf'),
      'blank subject': () => mcq().copyWith(subject: '  '),
      'marks zero': () => mcq().copyWith(defaultMarks: const Marks(0)),
      'marks over 9999.99': () =>
          mcq().copyWith(defaultMarks: const Marks(1000000)),
      'tag over 40': () => mcq().copyWith(tags: ['x' * 41]),
      'blank tag': () => mcq().copyWith(tags: const ['']),
      'tags over 20': () =>
          mcq().copyWith(tags: [for (var i = 0; i < 21; i++) 't$i']),
      'explanation over 5000': () => mcq().copyWith(explanation: 'x' * 5001),
      'mcq with acceptedAnswers': () =>
          mcq().copyWith(acceptedAnswers: const ['1']),
      'essay with options': () => const QuestionDraft(
        subject: 'math',
        stage: 'secondary',
        type: 'essay',
        difficulty: 'easy',
        text: 't',
        options: ['a', 'b'],
      ),
      'numeric with correctOptions': () =>
          numeric(const ['1']).copyWith(correctOptions: const [0]),
      'bad image id': () => mcq().copyWith(imageId: 'nope'),
    };
    for (final e in bad.entries) {
      test('refused before enqueueing: ${e.key}', () async {
        await expectLater(
          repo.createQuestion(e.value()),
          throwsA(isA<ArgumentError>()),
        );
        expect(await outbox.pending(), isEmpty);
        expect(await db.query('question_bank'), isEmpty);
      });
    }

    test(
      'an image alone is a question; a blank option is fine in an image',
      () async {
        await repo.createQuestion(
          mcq(
            text: null,
            options: const ['', '', '', ''],
            optionsInImage: true,
          ).copyWith(imageId: _q1),
        );
        final p = await lastPayload();
        expect(p['imageId'], _q1);
        expect(p['options'], ['', '', '', '']);
      },
    );
  });

  group('question projection', () {
    test(
      'a created question shows at once, pending, with its answer key',
      () async {
        final id = await repo.createQuestion(mcq());
        final list = await repo.watchQuestions().first;
        expect(list.single.pending, isTrue);
        final q = list.single.question;
        expect(q.id, id);
        expect(q.correctOptions, [2, 0]);
        expect(q.options, ['a', 'b', 'c', 'd']);
        expect(q.defaultMarks, const Marks(100));
        expect(q.tags, isEmpty);
        expect(q.timesUsed, 0);
      },
    );

    test(
      're-projecting create is idempotent and never overwrites a server row',
      () async {
        await repo.createQuestion(mcq());
        final e = (await outbox.pending()).single;
        final spec = kCommandSpecs['question.create']!;
        await db.transaction(
          (tx) => spec.applyLocal(tx, e.payloadMap, e.commandId),
        );
        expect((await db.query('question_bank')).length, 1);
        final id = e.payloadMap['id'] as String;
        final feed = feedTableFor('question_bank')!;
        await db.insert(
          'question_bank',
          feed.toRow(id, feedQuestion(id, text: 'من الخادم')),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await db.transaction(
          (tx) => spec.applyLocal(tx, e.payloadMap, e.commandId),
        );
        final row = (await repo.watchQuestions().first).single;
        expect(row.question.text, 'من الخادم');
        expect(row.pending, isFalse);
      },
    );

    test(
      'patch merges into the row; an authoritative row stays pending 0',
      () async {
        await seed('question_bank', feedQuestion(_q1));
        await repo.patchQuestion(_q1, {
          'text': 'نص جديد',
          'difficulty': 'hard',
        });
        final row = (await repo.watchQuestions().first).single;
        expect(row.question.text, 'نص جديد');
        expect(row.question.difficulty, Difficulty.hard);
        expect(row.pending, isFalse);
        expect(await lastPayload(), {
          'id': _q1,
          'fields': {'text': 'نص جديد', 'difficulty': 'hard'},
        });
      },
    );

    test(
      'patch of a pending row rewrites pending_command_id to the latest command',
      () async {
        final id = await repo.createQuestion(mcq());
        await repo.patchQuestion(id, {'text': 'تعديل'});
        final rows = await db.query('question_bank');
        final last = (await outbox.pending()).last;
        expect(rows.single[kPendingColumn], 1);
        expect(rows.single[kPendingCommandColumn], last.commandId);
      },
    );

    test(
      'patch validates against the merged question (type change needs its fields)',
      () async {
        await seed('question_bank', feedQuestion(_q1));
        await expectLater(
          repo.patchQuestion(_q1, {'type': 'numeric'}),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          repo.patchQuestion(_q1, {
            'correctOptions': [9],
          }),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          repo.patchQuestion(_q1, {'bogus': 1}),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          repo.patchQuestion(_q1, {}),
          throwsA(isA<ArgumentError>()),
        );
        expect(await outbox.pending(), isEmpty);
        await repo.patchQuestion(_q1, {
          'type': 'numeric',
          'acceptedAnswers': ['4'],
          'options': null,
          'optionCount': null,
          'correctOptions': null,
        });
        final q = (await repo.watchQuestions().first).single.question;
        expect(q.type, QuestionType.numeric);
        expect(q.acceptedAnswers, ['4']);
        expect(q.options, isNull);
      },
    );

    test(
      'delete sends entity.delete and soft-deletes locally (hidden)',
      () async {
        await seed('question_bank', feedQuestion(_q1));
        await repo.deleteQuestion(_q1);
        expect(await lastPayload(), {'entity': 'question', 'id': _q1});
        expect(await repo.watchQuestions().first, isEmpty);
        final raw = (await db.query('question_bank')).single;
        expect(raw['deleted_at'], isNotNull);
      },
    );

    test('a server-deleted question from the feed is hidden', () async {
      await seed(
        'question_bank',
        feedQuestion(_q1, deletedAt: '2026-12-01T10:00:00.000Z'),
      );
      expect(await repo.watchQuestions().first, isEmpty);
    });

    test('watchQuestions filters by lesson', () async {
      await seed('question_bank', feedQuestion(_q1, lessonId: _l1));
      await seed(
        'question_bank',
        feedQuestion('00000000-0000-4000-8000-0000000000b2', lessonId: _l2),
      );
      expect(
        (await repo.watchQuestions(lessonId: _l1).first).single.question.id,
        _q1,
      );
      expect((await repo.watchQuestions().first).length, 2);
    });
  });

  group('lessons', () {
    const draft = LessonDraft(
      subject: 'math',
      stage: 'secondary',
      gradeYear: '3rd_secondary',
      term: 'term1',
      name: '  الفصل الأول ',
    );

    test('create enqueues contract keys only and shows pending', () async {
      final id = await repo.createLesson(draft);
      final p = await lastPayload();
      expect(_lessonKeys.containsAll(p.keys), isTrue, reason: '${p.keys}');
      expect(p['name'], 'الفصل الأول');
      expect(p['id'], id);
      final list = await repo.watchLessons().first;
      expect(list.single.pending, isTrue);
      expect(list.single.lesson.name, 'الفصل الأول');
      expect(list.single.lesson.sortOrder, 0);
    });

    test('create refuses what the strict schema refuses', () async {
      for (final d in [
        const LessonDraft(subject: 'math', stage: 'secondary', name: ' '),
        LessonDraft(subject: 'math', stage: 'secondary', name: 'x' * 201),
        LessonDraft(subject: 'x' * 101, stage: 'secondary', name: 'n'),
        const LessonDraft(subject: 'math', stage: 'kg', name: 'n'),
        const LessonDraft(
          subject: 'math',
          stage: 'secondary',
          gradeYear: '1st_primary',
          name: 'n',
        ),
        const LessonDraft(
          subject: 'math',
          stage: 'secondary',
          term: 'term3',
          name: 'n',
        ),
        const LessonDraft(
          subject: 'math',
          stage: 'secondary',
          name: 'n',
          sortOrder: -1,
        ),
        const LessonDraft(
          subject: 'math',
          stage: 'secondary',
          name: 'n',
          sortOrder: 100001,
        ),
      ]) {
        await expectLater(repo.createLesson(d), throwsA(isA<ArgumentError>()));
      }
      expect(await outbox.pending(), isEmpty);
    });

    test(
      'create never duplicates an authoritative natural key (case-insensitive)',
      () async {
        await seed('lessons', {
          ...feedLesson(_l1),
          'subject': 'Math',
          'name': 'الفصل الأول',
        });
        await repo.createLesson(draft.copyWith(subject: 'math'));
        expect((await db.query('lessons')).length, 1);
        expect((await repo.watchLessons().first).single.pending, isFalse);
      },
    );

    test('re-projecting create is idempotent', () async {
      await repo.createLesson(draft);
      final e = (await outbox.pending()).single;
      await db.transaction(
        (tx) => kCommandSpecs['lesson.create']!.applyLocal(
          tx,
          e.payloadMap,
          e.commandId,
        ),
      );
      expect((await db.query('lessons')).length, 1);
    });

    test(
      'patch merges; delete removes the row; both go through the outbox',
      () async {
        await seed('lessons', feedLesson(_l1));
        await repo.patchLesson(_l1, {'name': 'الباب الثاني', 'term': null});
        final l = (await repo.watchLessons().first).single.lesson;
        expect(l.name, 'الباب الثاني');
        expect(l.term, isNull);
        expect(await lastPayload(), {
          'id': _l1,
          'fields': {'name': 'الباب الثاني', 'term': null},
        });
        await expectLater(
          repo.patchLesson(_l1, {}),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          repo.patchLesson(_l1, {'gradeYear': '1st_primary'}),
          throwsA(isA<ArgumentError>()),
        );
        await repo.deleteLesson(_l1);
        expect(await lastPayload(), {'entity': 'lesson', 'id': _l1});
        expect(await repo.watchLessons().first, isEmpty);
        expect(await types(), ['lesson.patch', 'entity.delete']);
      },
    );
  });

  group('lesson re-keying on lesson.create result (P3-9)', () {
    CommandResult applied(String commandId, {Map<String, dynamic>? data}) =>
        CommandResult(
          commandId: commandId,
          status: CommandStatus.applied,
          data: data,
        );

    Future<void> onResult(Map<String, dynamic> payload, CommandResult r) =>
        db.transaction(
          (tx) => kCommandSpecs['lesson.create']!.onResult!(tx, payload, r),
        );

    test('re-keys the lesson and keeps its questions linked', () async {
      final oldId = await repo.createLesson(
        const LessonDraft(subject: 'math', stage: 'secondary', name: 'ف1'),
      );
      final qid = await repo.createQuestion(mcq(lessonId: oldId));
      final before = await outbox.pending();
      final create = before.first;
      await onResult(
        create.payloadMap,
        applied(create.commandId, data: {'canonicalId': _l2}),
      );
      final lessons = await repo.watchLessons().first;
      expect(lessons.single.lesson.id, _l2);
      expect(lessons.single.lesson.name, 'ف1');
      final qs = await repo.watchQuestions(lessonId: _l2).first;
      expect(qs.single.question.id, qid);
      expect(qs.single.question.lessonId, _l2);
      expect(await repo.watchQuestions(lessonId: oldId).first, isEmpty);
      // the index column and the stored data agree
      final raw = (await db.query('question_bank')).single;
      expect(raw['lesson_id'], _l2);
      expect(jsonDecode(raw['data']! as String)['lessonId'], _l2);
    });

    test('outbox payloads naming the old id are left alone', () async {
      final oldId = await repo.createLesson(
        const LessonDraft(subject: 'math', stage: 'secondary', name: 'ف1'),
      );
      await repo.createQuestion(mcq(lessonId: oldId));
      await repo.patchLesson(oldId, {'name': 'ف2'});
      final before = [for (final e in await outbox.pending()) e.payload];
      final create = (await outbox.pending()).first;
      await onResult(
        create.payloadMap,
        applied(create.commandId, data: {'canonicalId': _l2}),
      );
      expect([for (final e in await outbox.pending()) e.payload], before);
    });

    test(
      'a pending command naming the alias still projects onto the canonical lesson',
      () async {
        final oldId = await repo.createLesson(
          const LessonDraft(subject: 'math', stage: 'secondary', name: 'ف1'),
        );
        final create = (await outbox.pending()).first;
        await onResult(
          create.payloadMap,
          applied(create.commandId, data: {'canonicalId': _l2}),
        );
        // Sent later (outbox order) but still naming the alias.
        await repo.patchLesson(oldId, {'name': 'ف9'});
        await repo.createQuestion(mcq(lessonId: oldId));
        expect((await repo.watchLessons().first).single.lesson.name, 'ف9');
        expect((await repo.watchQuestions(lessonId: _l2).first).length, 1);
      },
    );

    test(
      'when the canonical lesson already arrived, the local copy is dropped and questions re-pointed',
      () async {
        final oldId = await repo.createLesson(
          const LessonDraft(subject: 'math', stage: 'secondary', name: 'ف1'),
        );
        await repo.createQuestion(mcq(lessonId: oldId));
        await seed('lessons', feedLesson(_l2, name: 'ف1'));
        final create = (await outbox.pending()).first;
        await onResult(
          create.payloadMap,
          applied(create.commandId, data: {'canonicalId': _l2}),
        );
        final ids = [for (final r in await db.query('lessons')) r['id']];
        expect(ids, [_l2]);
        expect((await repo.watchQuestions(lessonId: _l2).first).length, 1);
      },
    );

    test('no canonicalId, or the same id: nothing changes', () async {
      final id = await repo.createLesson(
        const LessonDraft(subject: 'math', stage: 'secondary', name: 'ف1'),
      );
      final create = (await outbox.pending()).first;
      await onResult(create.payloadMap, applied(create.commandId));
      await onResult(
        create.payloadMap,
        applied(create.commandId, data: {'canonicalId': id}),
      );
      expect((await repo.watchLessons().first).single.lesson.id, id);
    });
  });

  group('bank images', () {
    Uint8List noisyJpeg(int w, int h, {int quality = 100}) {
      final rnd = Random(7);
      final image = img.Image(width: w, height: h);
      for (final p in image) {
        p
          ..r = rnd.nextInt(256)
          ..g = rnd.nextInt(256)
          ..b = rnd.nextInt(256);
      }
      return Uint8List.fromList(img.encodeJpg(image, quality: quality));
    }

    test(
      'downscaleToJpeg: max side 1600, JPEG, at most 2 097 152 bytes',
      () async {
        final big = noisyJpeg(2400, 1800);
        expect(big.length, greaterThan(3 * 1024 * 1024));
        final out = downscaleBankImage(big);
        expect(out.length, lessThanOrEqualTo(2097152));
        final d = img.decodeJpg(out)!;
        expect(max(d.width, d.height), lessThanOrEqualTo(1600));
        expect(d.width / d.height, closeTo(2400 / 1800, 0.02));
      },
    );

    test('downscale steps the quality down until it fits', () {
      final src = noisyJpeg(1000, 1000);
      final loose = downscaleBankImage(src, maxBytes: 4 * 1024 * 1024);
      final tight = downscaleBankImage(src, maxBytes: loose.length ~/ 2);
      expect(tight.length, lessThanOrEqualTo(loose.length ~/ 2));
      expect(tight.length, lessThan(loose.length));
    });

    test('an unreadable file is an error, a never-fitting limit too', () {
      expect(
        () => downscaleBankImage(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<BankImageException>()),
      );
      expect(
        () => downscaleBankImage(noisyJpeg(300, 300), maxBytes: 10),
        throwsA(isA<BankImageException>()),
      );
    });

    test(
      'a 3 MB image is downscaled to 2 097 152 bytes or less before the PUT, with exactly the returned headers',
      () async {
        final big = noisyJpeg(2400, 1800);
        expect(big.length, greaterThan(3000000));
        Map<String, dynamic>? urlBody;
        Uint8List? put;
        Map<String, String>? putHeaders;
        String? putUrl;
        final client = MockClient((req) async {
          if (req.method == 'PUT') {
            put = req.bodyBytes;
            putHeaders = req.headers;
            putUrl = req.url.toString();
            return http.Response('', 200);
          }
          throw StateError('unexpected ${req.method} ${req.url}');
        });
        final urls = _FakeUrls((items) {
          urlBody = {
            'imageId': items.single.imageId,
            'contentType': items.single.contentType,
            'bytes': items.single.bytes,
          };
          return [
            BankImageUploadUrl.fromJson({
              'imageId': items.single.imageId,
              'url':
                  'https://store.test/t/x/qbank/${items.single.imageId}?sig=1',
              'expiresAt': '2026-12-03T10:00:00Z',
              'headers': {'content-type': 'image/jpeg', 'x-amz-meta-a': 'b'},
            }),
          ];
        });
        final r = QuestionBankRepository(
          db: db,
          outbox: outbox,
          imageUrls: urls,
          putClient: client,
        );
        final id = await r.uploadImage(big, 'image/png');
        expect(put!.length, lessThanOrEqualTo(2097152));
        expect(put!.length, lessThan(big.length));
        expect(urlBody!['imageId'], id);
        expect(urlBody!['contentType'], 'image/jpeg');
        expect(urlBody!['bytes'], put!.length);
        expect(putUrl, 'https://store.test/t/x/qbank/$id?sig=1');
        expect(putHeaders, {'content-type': 'image/jpeg', 'x-amz-meta-a': 'b'});
        final d = img.decodeJpg(put!)!;
        expect(max(d.width, d.height), lessThanOrEqualTo(1600));
        expect(RegExp(r'^[0-9a-f-]{36}$').hasMatch(id), isTrue);
      },
    );

    test(
      'a failed PUT or failed URL request throws and returns no id',
      () async {
        final small = noisyJpeg(64, 64, quality: 90);
        final urls = _FakeUrls(
          (items) => [
            BankImageUploadUrl.fromJson({
              'imageId': items.single.imageId,
              'url': 'https://store.test/x',
              'expiresAt': 'z',
              'headers': <String, String>{},
            }),
          ],
        );
        final failing = QuestionBankRepository(
          db: db,
          outbox: outbox,
          imageUrls: urls,
          putClient: MockClient((_) async => http.Response('no', 403)),
        );
        await expectLater(
          failing.uploadImage(small, 'image/jpeg'),
          throwsA(isA<BankImageException>()),
        );
        final noUrls = QuestionBankRepository(
          db: db,
          outbox: outbox,
          imageUrls: _FakeUrls((_) => throw NetworkException('offline')),
          putClient: MockClient((_) async => http.Response('', 200)),
        );
        await expectLater(
          noUrls.uploadImage(small, 'image/jpeg'),
          throwsA(isA<BankImageException>()),
        );
        await expectLater(
          repo.uploadImage(small, 'image/jpeg'),
          throwsA(isA<BankImageException>()),
        );
      },
    );
  });
}

class _FakeUrls implements BankImageUrlSource {
  _FakeUrls(this._f);

  final List<BankImageUploadUrl> Function(List<BankImageUpload>) _f;

  @override
  Future<List<BankImageUploadUrl>> bankImageUploadUrls(
    List<BankImageUpload> items,
  ) async => _f(items);
}
