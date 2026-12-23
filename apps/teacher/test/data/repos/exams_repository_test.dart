import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_specs.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/ffi_db_opener.dart';

const _g1 = '00000000-0000-4000-8000-0000000000e1';
const _e1 = '00000000-0000-4000-8000-0000000000f1';
const _q1 = '00000000-0000-4000-8000-0000000000b1';
const _q2 = '00000000-0000-4000-8000-0000000000b2';
const _q3 = '00000000-0000-4000-8000-0000000000b3';
const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _staff1 = '00000000-0000-4000-8000-0000000000d1';

const _createKeys = {
  'id',
  'kind',
  'groupId',
  'title',
  'subject',
  'term',
  'examDate',
  'durationMinutes',
  'settings',
};
const _settingKeys = {
  'shuffleQuestions',
  'shuffleOptions',
  'allowBack',
  'questionsPerStudent',
  'essaysPerStudent',
  'participantStudentIds',
  'smartStudents',
  'bonusStudentIds',
  'showWrongAnswersStudentIds',
  'essayGraders',
};

Map<String, dynamic> feedExam(
  String id, {
  String status = 'draft',
  String kind = 'online',
  String title = 'امتحان الشهر',
  int? qps,
}) => {
  'id': id,
  'groupId': _g1,
  'kind': kind,
  'title': title,
  'subject': 'math',
  'term': 'term1',
  'examDate': '2026-12-10',
  'durationMinutes': 45,
  'shuffleQuestions': false,
  'shuffleOptions': false,
  'allowBack': true,
  'questionsPerStudent': qps,
  'essaysPerStudent': null,
  'participantStudentIds': <String>[],
  'smartStudents': <Map<String, dynamic>>[],
  'bonusStudentIds': <String>[],
  'showWrongAnswersStudentIds': <String>[],
  'essayGraders': <Map<String, dynamic>>[],
  'status': status,
  'questionsHash': null,
  'essaysHash': null,
  'questionCount': 0,
  'essayCount': 0,
  'bonusCount': 0,
  'marksPool': '0.00',
  'createdAt': '2026-12-01T10:00:00.000Z',
  'updatedAt': '2026-12-01T10:00:00.000Z',
};

Map<String, dynamic> feedQuestion(
  String id, {
  String type = 'mcq',
  String marks = '1.00',
}) => {
  'id': id,
  'subject': 'math',
  'stage': 'secondary',
  'gradeYear': '3rd_secondary',
  'term': 'term1',
  'lessonId': null,
  'type': type,
  'text': 'سؤال',
  'textAr': null,
  'imageId': null,
  'optionCount': type == 'mcq' ? 4 : null,
  'options': type == 'mcq' ? ['1', '2', '3', '4'] : null,
  'optionsAr': null,
  'optionsInImage': false,
  'correctOptions': type == 'mcq' ? [0] : null,
  'acceptedAnswers': type == 'numeric' ? ['4'] : null,
  'explanation': null,
  'explanationImageId': null,
  'difficulty': 'easy',
  'tags': <String>[],
  'defaultMarks': marks,
  'timesUsed': 0,
  'deletedAt': null,
  'updatedAt': '2026-12-01T10:00:00.000Z',
};

ExamDraft draft({
  String kind = 'online',
  String title = 'امتحان الفصل',
  String subject = 'math',
  String? term = 'term1',
  String date = '2026-12-10',
  int duration = 45,
  ExamSettingsDraft settings = const ExamSettingsDraft(),
  String groupId = _g1,
  Marks? paperTotal,
}) => ExamDraft(
  kind: kind,
  groupId: groupId,
  title: title,
  subject: subject,
  term: term,
  examDate: date,
  durationMinutes: duration,
  settings: settings,
  paperTotal: paperTotal,
);

String uuid(int n) =>
    '00000000-0000-4000-8000-${n.toRadixString(16).padLeft(12, '0')}';

void main() {
  late Database db;
  late Outbox outbox;
  late ExamsRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = ExamsRepository(db: db, outbox: outbox);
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

  Future<ExamRow> row(String id) async => (await repo.watchOne(id).first)!.exam;

  group('specs', () {
    test('registered with Arabic labels and the server permissions', () {
      const perms = {
        'exam.create': 'create_exams',
        'exam.patch': 'create_exams',
        'exam.set_questions': 'create_exams',
        'exam.set_status': 'run_exams',
        'exam.regrade': 'create_exams',
      };
      for (final e in perms.entries) {
        expect(kCommandSpecs[e.key]!.labelAr, isNotEmpty, reason: e.key);
        expect(kCommandSpecs[e.key]!.permission, e.value, reason: e.key);
      }
    });

    test('entity.delete gains an exam handler, still registered once', () {
      expect(entityDeleteHandlers.keys, contains('exam'));
      expect(entityDeleteHandlers.keys, contains('group'));
      expect(kCommandSpecs['entity.delete']!.labelAr, 'حذف');
    });
  });

  group('status transitions', () {
    List<String> from(ExamStatus s, [ExamKind k = ExamKind.online]) => [
      for (final t in allowedTransitions(s, k)) t.wire,
    ];

    test('ready offers exactly draft and running (paper: and finished)', () {
      expect(from(ExamStatus.ready), ['draft', 'running']);
      expect(from(ExamStatus.ready, ExamKind.paper), [
        'draft',
        'running',
        'finished',
      ]);
    });

    test('the other states follow the server table', () {
      expect(from(ExamStatus.draft), ['ready']);
      expect(from(ExamStatus.draft, ExamKind.paper), ['ready']);
      expect(from(ExamStatus.running), ['paused', 'finished']);
      expect(from(ExamStatus.paused), ['running', 'finished']);
      expect(from(ExamStatus.finished), ['running']);
      expect(from(ExamStatus.finished, ExamKind.paper), ['running']);
      expect(from(ExamStatus.deleted), isEmpty);
      expect(from(ExamStatus.unknown), isEmpty);
    });

    test('marks written by hand can be shown to the families at once', () {
      expect(
        allowedTransitions(ExamStatus.draft, ExamKind.paper, marksOnly: true),
        [ExamStatus.ready, ExamStatus.finished],
      );
    });
  });

  group('a paper exam with a typed total and no questions', () {
    test('sends the total and goes from draft to finished', () async {
      final id = await repo.create(
        draft(kind: 'paper', paperTotal: const Marks(2050)),
      );
      final p = await lastPayload();
      expect(p.keys.toSet(), {..._createKeys, 'paperTotal'});
      expect(p['paperTotal'], '20.50');
      final e = await row(id);
      expect(e.paperTotal, const Marks(2050));
      expect(e.marksOnly, isTrue);
      await repo.setStatus(id, ExamStatus.finished);
      expect((await row(id)).status, ExamStatus.finished);
    });

    test('an exam without a total still cannot skip ahead', () async {
      final id = await repo.create(draft(kind: 'paper'));
      await expectLater(
        repo.setStatus(id, ExamStatus.finished),
        throwsArgumentError,
      );
    });

    test('the total is changed alone, or cleared with a move online', () async {
      final id = await repo.create(
        draft(kind: 'paper', paperTotal: const Marks(2000)),
      );
      await repo.patch(id, {'paperTotal': const Marks(3000)});
      expect((await lastPayload())['fields'], {'paperTotal': '30.00'});
      expect((await row(id)).paperTotal, const Marks(3000));
      await repo.patch(id, {'kind': 'online', 'paperTotal': null});
      expect((await row(id)).marksOnly, isFalse);
    });

    test('zero, too big and online totals are refused', () async {
      for (final d in [
        draft(kind: 'paper', paperTotal: const Marks(0)),
        draft(kind: 'paper', paperTotal: const Marks(1000000)),
        draft(paperTotal: const Marks(2000)),
      ]) {
        await expectLater(repo.create(d), throwsArgumentError);
      }
      expect(await outbox.pending(), isEmpty);
    });
  });

  test('essayGraderCandidates lists only active staff', () {
    StaffMember m(String id, String status) => StaffMember.fromJson({
      'id': id,
      'email': '$id@x.test',
      'displayName': id,
      'role': 'assistant',
      'permissions': <String>[],
      'status': status,
    });
    final all = [m('a', 'active'), m('b', 'disabled'), m('c', 'active')];
    expect([for (final s in essayGraderCandidates(all)) s.id], ['a', 'c']);
  });

  group('exam.create', () {
    test(
      'sends exactly the contract keys, settings with the table keys',
      () async {
        final id = await repo.create(
          draft(
            settings: const ExamSettingsDraft(
              shuffleQuestions: true,
              questionsPerStudent: 10,
              essaysPerStudent: 0,
              participantStudentIds: [_s1],
              smartStudents: [
                SmartStudent(studentId: _s1, hardCount: 3),
                SmartStudent(studentId: _s2),
              ],
              bonusStudentIds: [_s2],
              showWrongAnswersStudentIds: [_s1],
              essayGraders: [
                EssayGrader(staffId: _staff1, questionIds: [_q1]),
              ],
            ),
          ),
        );
        final p = await lastPayload();
        expect(p.keys.toSet(), _createKeys);
        expect(p['id'], id);
        expect(p['kind'], 'online');
        expect(p['groupId'], _g1);
        expect(p['title'], 'امتحان الفصل');
        expect(p['examDate'], '2026-12-10');
        expect(p['durationMinutes'], 45);
        final s = p['settings'] as Map<String, dynamic>;
        expect(s.keys.toSet(), _settingKeys);
        expect(s['shuffleQuestions'], isTrue);
        expect(s['allowBack'], isTrue);
        expect(s['questionsPerStudent'], 10);
        expect(s['essaysPerStudent'], 0);
        expect(s['smartStudents'], [
          {'studentId': _s1, 'hardCount': 3},
          {'studentId': _s2},
        ]);
        expect(s['essayGraders'], [
          {
            'staffId': _staff1,
            'questionIds': [_q1],
          },
        ]);
        expect(await types(), ['exam.create']);
      },
    );

    test('title is trimmed and a null term is sent as null', () async {
      await repo.create(draft(title: '  اختبار  ', term: null));
      final p = await lastPayload();
      expect(p['title'], 'اختبار');
      expect(p['term'], isNull);
      expect(p.containsKey('term'), isTrue);
    });

    test(
      'refuses what the strict schema refuses, enqueueing nothing',
      () async {
        final bad = <String, ExamDraft>{
          'empty title': draft(title: '  '),
          'long title': draft(title: 'x' * 201),
          'empty subject': draft(subject: ''),
          'long subject': draft(subject: 'x' * 101),
          'kind': draft(kind: 'oral'),
          'group id': draft(groupId: 'nope'),
          'term': draft(term: 'term3'),
          'date format': draft(date: '10/12/2026'),
          'impossible date': draft(date: '2026-02-30'),
          'duration 0': draft(duration: 0),
          'duration 601': draft(duration: 601),
          'qps 0': draft(
            settings: const ExamSettingsDraft(questionsPerStudent: 0),
          ),
          'qps 301': draft(
            settings: const ExamSettingsDraft(questionsPerStudent: 301),
          ),
          'essays -1': draft(
            settings: const ExamSettingsDraft(essaysPerStudent: -1),
          ),
          'essays 301': draft(
            settings: const ExamSettingsDraft(essaysPerStudent: 301),
          ),
          'duplicate participants': draft(
            settings: const ExamSettingsDraft(
              participantStudentIds: [_s1, _s1],
            ),
          ),
          'bad participant id': draft(
            settings: const ExamSettingsDraft(participantStudentIds: ['x']),
          ),
          '501 participants': draft(
            settings: ExamSettingsDraft(
              participantStudentIds: [for (var i = 0; i < 501; i++) uuid(i)],
            ),
          ),
          'duplicate smart': draft(
            settings: const ExamSettingsDraft(
              smartStudents: [
                SmartStudent(studentId: _s1),
                SmartStudent(studentId: _s1, hardCount: 1),
              ],
            ),
          ),
          '201 smart': draft(
            settings: ExamSettingsDraft(
              smartStudents: [
                for (var i = 0; i < 201; i++) SmartStudent(studentId: uuid(i)),
              ],
            ),
          ),
          'hardCount 301': draft(
            settings: const ExamSettingsDraft(
              smartStudents: [SmartStudent(studentId: _s1, hardCount: 301)],
            ),
          ),
          'hardCount -1': draft(
            settings: const ExamSettingsDraft(
              smartStudents: [SmartStudent(studentId: _s1, hardCount: -1)],
            ),
          ),
          'duplicate bonus': draft(
            settings: const ExamSettingsDraft(bonusStudentIds: [_s1, _s1]),
          ),
          'duplicate show-wrong': draft(
            settings: const ExamSettingsDraft(
              showWrongAnswersStudentIds: [_s1, _s1],
            ),
          ),
          '21 graders': draft(
            settings: ExamSettingsDraft(
              essayGraders: [
                for (var i = 0; i < 21; i++)
                  EssayGrader(staffId: uuid(i), questionIds: const []),
              ],
            ),
          ),
          'duplicate grader': draft(
            settings: const ExamSettingsDraft(
              essayGraders: [
                EssayGrader(staffId: _staff1, questionIds: []),
                EssayGrader(staffId: _staff1, questionIds: []),
              ],
            ),
          ),
          'duplicate grader question': draft(
            settings: const ExamSettingsDraft(
              essayGraders: [
                EssayGrader(staffId: _staff1, questionIds: [_q1, _q1]),
              ],
            ),
          ),
          'grader staff id': draft(
            settings: const ExamSettingsDraft(
              essayGraders: [EssayGrader(staffId: 'abc', questionIds: [])],
            ),
          ),
        };
        for (final e in bad.entries) {
          await expectLater(
            repo.create(e.value),
            throwsA(isA<ArgumentError>()),
            reason: e.key,
          );
        }
        expect(await outbox.pending(), isEmpty);
      },
    );

    test('the boundaries the schema allows are accepted', () async {
      await repo.create(
        draft(
          duration: 600,
          title: 'x' * 200,
          settings: ExamSettingsDraft(
            questionsPerStudent: 300,
            essaysPerStudent: 300,
            participantStudentIds: [for (var i = 0; i < 500; i++) uuid(i)],
            smartStudents: [
              for (var i = 0; i < 200; i++)
                SmartStudent(studentId: uuid(i), hardCount: 0),
            ],
          ),
        ),
      );
      expect(await types(), ['exam.create']);
    });
  });

  group('projection', () {
    test(
      'a created exam shows at once as a pending draft with no questions',
      () async {
        final id = await repo.create(draft());
        final list = await repo.watchAll().first;
        expect(list.single.pending, isTrue);
        final e = list.single.exam;
        expect(e.id, id);
        expect(e.status, ExamStatus.draft);
        expect(e.questionCount, 0);
        expect(e.questionsHash, isNull);
        expect(e.allowBack, isTrue);
        expect(e.title, 'امتحان الفصل');
        expect(e.kind, ExamKind.online);
      },
    );

    test(
      're-projecting create is idempotent and never overwrites a server row',
      () async {
        await repo.create(draft());
        final entry = (await outbox.pending()).single;
        final spec = kCommandSpecs['exam.create']!;
        await db.transaction(
          (tx) => spec.applyLocal(tx, entry.payloadMap, entry.commandId),
        );
        expect((await db.query('exams')).length, 1);
        final id = entry.payloadMap['id'] as String;
        final feed = feedTableFor('exams')!;
        await db.insert(
          'exams',
          feed.toRow(id, feedExam(id, title: 'من الخادم')),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await db.transaction(
          (tx) => spec.applyLocal(tx, entry.payloadMap, entry.commandId),
        );
        final r = (await repo.watchAll().first).single;
        expect(r.exam.title, 'من الخادم');
        expect(r.pending, isFalse);
        expect((await db.query('exams')).length, 1);
      },
    );

    test(
      'patch merges into the row and an authoritative row stays pending 0',
      () async {
        await seed('exams', feedExam(_e1));
        await repo.patch(_e1, {'title': 'عنوان جديد', 'durationMinutes': 60});
        final r = (await repo.watchAll().first).single;
        expect(r.exam.title, 'عنوان جديد');
        expect(r.exam.durationMinutes, 60);
        expect(r.pending, isFalse);
        expect(await lastPayload(), {
          'id': _e1,
          'fields': {'title': 'عنوان جديد', 'durationMinutes': 60},
        });
      },
    );

    test(
      'a later command rewrites pending_command_id of a pending row',
      () async {
        final id = await repo.create(draft());
        await repo.patch(id, {'title': 'تعديل'});
        var last = (await outbox.pending()).last;
        var rows = await db.query('exams');
        expect(rows.single[kPendingColumn], 1);
        expect(rows.single[kPendingCommandColumn], last.commandId);
        await repo.setStatus(id, ExamStatus.ready);
        last = (await outbox.pending()).last;
        rows = await db.query('exams');
        expect(rows.single[kPendingCommandColumn], last.commandId);
        await repo.setQuestions(id, [const ExamQuestionPick(_q1)]);
        last = (await outbox.pending()).last;
        rows = await db.query('exams');
        expect(rows.single[kPendingCommandColumn], last.commandId);
      },
    );

    test('delete hides the exam and keeps the status index in step', () async {
      await seed('exams', feedExam(_e1));
      await repo.delete(_e1);
      expect(await repo.watchAll().first, isEmpty);
      final rows = await db.query('exams');
      expect(rows.single['status'], 'deleted');
      expect(await lastPayload(), {'entity': 'exam', 'id': _e1});
      expect(await types(), ['entity.delete']);
    });

    test('watchAll orders newest first', () async {
      await seed('exams', {
        ...feedExam(_e1),
        'createdAt': '2026-12-01T10:00:00.000Z',
      });
      await seed('exams', {
        ...feedExam('00000000-0000-4000-8000-0000000000f2'),
        'createdAt': '2026-12-02T10:00:00.000Z',
      });
      final list = await repo.watchAll().first;
      expect(list.first.exam.id, '00000000-0000-4000-8000-0000000000f2');
    });
  });

  group('exam.patch', () {
    test('refuses unknown keys, empty fields and bad values', () async {
      await seed('exams', feedExam(_e1));
      for (final f in <Map<String, dynamic>>[
        {},
        {'bogus': 1},
        {'title': ''},
        {'durationMinutes': 0},
        {'examDate': '2026-13-01'},
        {'questionsPerStudent': 0},
        {'term': 'x'},
        {
          'participantStudentIds': ['x'],
        },
        {'id': _e1},
        {'status': 'ready'},
      ]) {
        await expectLater(
          repo.patch(_e1, f),
          throwsA(isA<ArgumentError>()),
          reason: '$f',
        );
      }
      expect(await outbox.pending(), isEmpty);
    });

    test(
      'locked fields cannot change once the exam left draft/ready',
      () async {
        await seed('exams', feedExam(_e1, status: 'running', qps: 5));
        for (final f in <Map<String, dynamic>>[
          {'kind': 'paper'},
          {'questionsPerStudent': 6},
          {'essaysPerStudent': 2},
          {'shuffleQuestions': true},
          {'shuffleOptions': true},
          {
            'bonusStudentIds': [_s1],
          },
          {
            'smartStudents': [
              {'studentId': _s1},
            ],
          },
        ]) {
          await expectLater(
            repo.patch(_e1, f),
            throwsA(isA<ExamLockedException>()),
            reason: '$f',
          );
        }
        expect(await outbox.pending(), isEmpty);
        // The current value and the always-editable fields go through.
        await repo.patch(_e1, {'questionsPerStudent': 5});
        await repo.patch(_e1, {
          'title': 'x',
          'participantStudentIds': [_s1],
        });
        expect(await types(), ['exam.patch', 'exam.patch']);
      },
    );

    test('a draft or ready exam may change anything', () async {
      for (final s in ['draft', 'ready']) {
        await db.delete('exams');
        await seed('exams', feedExam(_e1, status: s));
        await repo.patch(_e1, {'kind': 'paper', 'questionsPerStudent': 3});
      }
      expect(await types(), ['exam.patch', 'exam.patch']);
    });
  });

  group('exam.set_questions', () {
    test(
      'sends picks in order with marks as strings and bonus flags',
      () async {
        await seed('exams', feedExam(_e1));
        await repo.setQuestions(_e1, [
          const ExamQuestionPick(_q2),
          const ExamQuestionPick(_q1, marks: Marks(250), bonus: true),
          const ExamQuestionPick(_q3, marks: Marks(100)),
        ]);
        expect(await lastPayload(), {
          'examId': _e1,
          'questions': [
            {'bankQuestionId': _q2},
            {'bankQuestionId': _q1, 'marks': '2.50', 'bonus': true},
            {'bankQuestionId': _q3, 'marks': '1.00'},
          ],
        });
      },
    );

    test(
      '0 picks is allowed (clears the set); 300 allowed, 301 refused',
      () async {
        await seed('exams', feedExam(_e1));
        await repo.setQuestions(_e1, const []);
        expect((await lastPayload())['questions'], isEmpty);
        await repo.setQuestions(_e1, [
          for (var i = 0; i < 300; i++) ExamQuestionPick(uuid(i)),
        ]);
        await expectLater(
          repo.setQuestions(_e1, [
            for (var i = 0; i < 301; i++) ExamQuestionPick(uuid(i)),
          ]),
          throwsA(isA<ArgumentError>()),
        );
        expect(await types(), ['exam.set_questions', 'exam.set_questions']);
      },
    );

    test(
      'refuses duplicates, bad ids and marks that are not > 0 or too big',
      () async {
        await seed('exams', feedExam(_e1));
        for (final picks in <List<ExamQuestionPick>>[
          [const ExamQuestionPick(_q1), const ExamQuestionPick(_q1)],
          [const ExamQuestionPick('nope')],
          [const ExamQuestionPick(_q1, marks: Marks(0))],
          [const ExamQuestionPick(_q1, marks: Marks(-100))],
          [const ExamQuestionPick(_q1, marks: Marks(1000000))],
        ]) {
          await expectLater(
            repo.setQuestions(_e1, picks),
            throwsA(isA<ArgumentError>()),
          );
        }
        await repo.setQuestions(_e1, [
          const ExamQuestionPick(_q1, marks: Marks(999999)),
          const ExamQuestionPick(_q2, marks: Marks(1)),
        ]);
        expect((await lastPayload())['questions'], [
          {'bankQuestionId': _q1, 'marks': '9999.99'},
          {'bankQuestionId': _q2, 'marks': '0.01'},
        ]);
        expect(await types(), ['exam.set_questions']);
      },
    );

    test('allowed only in draft or ready', () async {
      for (final s in ['running', 'paused', 'finished']) {
        await db.delete('exams');
        await seed('exams', feedExam(_e1, status: s));
        await expectLater(
          repo.setQuestions(_e1, [const ExamQuestionPick(_q1)]),
          throwsA(isA<ExamLockedException>()),
          reason: s,
        );
      }
      for (final s in ['draft', 'ready']) {
        await db.delete('exams');
        await seed('exams', feedExam(_e1, status: s));
        await repo.setQuestions(_e1, [const ExamQuestionPick(_q1)]);
      }
      expect(await types(), ['exam.set_questions', 'exam.set_questions']);
    });

    test('the picks are remembered and the summary follows the bank', () async {
      await seed('exams', feedExam(_e1));
      await seed('question_bank', feedQuestion(_q1, marks: '2.00'));
      await seed('question_bank', feedQuestion(_q2, type: 'essay'));
      await seed('question_bank', feedQuestion(_q3));
      expect(await repo.picksOf(_e1), isNull);
      await repo.setQuestions(_e1, [
        const ExamQuestionPick(_q1),
        const ExamQuestionPick(_q2, marks: Marks(300)),
        const ExamQuestionPick(_q3, bonus: true),
      ]);
      final picks = (await repo.picksOf(_e1))!;
      expect([for (final p in picks) p.bankQuestionId], [_q1, _q2, _q3]);
      expect(picks[1].marks, const Marks(300));
      expect(picks[2].bonus, isTrue);
      final e = await row(_e1);
      expect(e.questionCount, 3);
      expect(e.essayCount, 1);
      expect(e.bonusCount, 1);
      // The pool counts the non-bonus questions: 2.00 + 3.00.
      expect(e.marksPool, const Marks(500));
    });

    test('re-projecting is idempotent', () async {
      await seed('exams', feedExam(_e1));
      await repo.setQuestions(_e1, [const ExamQuestionPick(_q1)]);
      final entry = (await outbox.pending()).single;
      final spec = kCommandSpecs['exam.set_questions']!;
      for (var i = 0; i < 2; i++) {
        await db.transaction(
          (tx) => spec.applyLocal(tx, entry.payloadMap, entry.commandId),
        );
      }
      expect((await repo.picksOf(_e1))!.length, 1);
      expect((await db.query('exams')).length, 1);
    });
  });

  group('exam.set_status', () {
    test('sends the status and updates the row', () async {
      await seed('exams', feedExam(_e1));
      await repo.setStatus(_e1, ExamStatus.ready);
      expect(await lastPayload(), {'examId': _e1, 'status': 'ready'});
      expect((await row(_e1)).status, ExamStatus.ready);
      expect((await db.query('exams')).single['status'], 'ready');
    });

    test('refuses a move the server would refuse', () async {
      await seed('exams', feedExam(_e1));
      for (final s in [
        ExamStatus.running,
        ExamStatus.paused,
        ExamStatus.finished,
        ExamStatus.deleted,
        ExamStatus.unknown,
      ]) {
        await expectLater(
          repo.setStatus(_e1, s),
          throwsA(isA<ArgumentError>()),
          reason: s.wire,
        );
      }
      expect(await outbox.pending(), isEmpty);
    });

    test('ready -> finished is for paper exams only', () async {
      await seed('exams', feedExam(_e1, status: 'ready'));
      await expectLater(
        repo.setStatus(_e1, ExamStatus.finished),
        throwsA(isA<ArgumentError>()),
      );
      await db.delete('exams');
      await seed('exams', feedExam(_e1, status: 'ready', kind: 'paper'));
      await repo.setStatus(_e1, ExamStatus.finished);
      expect((await row(_e1)).status, ExamStatus.finished);
    });

    test('the current status is a no-op (nothing enqueued)', () async {
      await seed('exams', feedExam(_e1, status: 'running'));
      await repo.setStatus(_e1, ExamStatus.running);
      expect(await outbox.pending(), isEmpty);
    });

    test('a deleted exam cannot move', () async {
      await seed('exams', feedExam(_e1, status: 'deleted'));
      await expectLater(
        repo.setStatus(_e1, ExamStatus.ready),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('exam.regrade', () {
    test(
      'set_key with correctOptions, set_key with answers, cancel, restore',
      () async {
        await seed('exams', feedExam(_e1, status: 'finished'));
        await repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          correctOptions: const [2, 0],
        );
        expect(await lastPayload(), {
          'examId': _e1,
          'questionId': _q1,
          'action': 'set_key',
          'correctOptions': [2, 0],
        });
        await repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          acceptedAnswers: const ['4', '1/2'],
        );
        expect((await lastPayload())['acceptedAnswers'], ['4', '1/2']);
        await repo.regrade(_e1, _q1, RegradeAction.cancel);
        expect(await lastPayload(), {
          'examId': _e1,
          'questionId': _q1,
          'action': 'cancel',
        });
        await repo.regrade(_e1, _q1, RegradeAction.restore);
        expect((await lastPayload())['action'], 'restore');
      },
    );

    test('refuses a key that does not fit the action', () async {
      await seed('exams', feedExam(_e1, status: 'finished'));
      final bad = <Future<void> Function()>[
        () => repo.regrade(_e1, _q1, RegradeAction.setKey),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          correctOptions: const [1],
          acceptedAnswers: const ['4'],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          correctOptions: const [],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          correctOptions: const [6],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          correctOptions: const [1, 1],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          correctOptions: const [0, 1, 2, 3, 4, 5, 0],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          acceptedAnswers: const ['abc'],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          acceptedAnswers: const [],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.setKey,
          acceptedAnswers: [for (var i = 0; i < 11; i++) '$i'],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.cancel,
          correctOptions: const [0],
        ),
        () => repo.regrade(
          _e1,
          _q1,
          RegradeAction.restore,
          acceptedAnswers: const ['1'],
        ),
        () => repo.regrade('nope', _q1, RegradeAction.cancel),
        () => repo.regrade(_e1, 'nope', RegradeAction.cancel),
      ];
      for (var i = 0; i < bad.length; i++) {
        await expectLater(
          bad[i](),
          throwsA(isA<ArgumentError>()),
          reason: '$i',
        );
      }
      expect(await outbox.pending(), isEmpty);
    });

    test('a deleted exam cannot be regraded', () async {
      await seed('exams', feedExam(_e1, status: 'deleted'));
      await expectLater(
        repo.regrade(_e1, _q1, RegradeAction.cancel),
        throwsA(isA<ArgumentError>()),
      );
    });

    test(
      'history is recorded, survives the command leaving the outbox',
      () async {
        await seed('exams', feedExam(_e1, status: 'finished'));
        expect(await repo.hasRegradeHistory(_e1), isFalse);
        await repo.regrade(_e1, _q1, RegradeAction.cancel);
        expect(await repo.hasRegradeHistory(_e1), isTrue);
        expect(await repo.hasRegradeHistory(uuid(99)), isFalse);
        await db.delete('outbox');
        expect(await repo.hasRegradeHistory(_e1), isTrue);
        // Re-projection stays idempotent.
        await repo.regrade(_e1, _q1, RegradeAction.restore);
        expect(await repo.hasRegradeHistory(_e1), isTrue);
      },
    );
  });
}
