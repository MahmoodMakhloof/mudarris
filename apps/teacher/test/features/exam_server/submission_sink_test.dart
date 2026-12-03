import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/exam_server/data/submission_sink.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/ffi_db_opener.dart';

const _exam = '00000000-0000-4000-8000-0000000000f1';
const _s1 = '00000000-0000-4000-8000-000000000a01';
const _s2 = '00000000-0000-4000-8000-000000000a02';
const _q1 = '00000000-0000-4000-8000-0000000000c1';
const _q2 = '00000000-0000-4000-8000-0000000000c2';

void main() {
  late Database db;
  late Outbox outbox;
  var now = DateTime.utc(2026, 12, 3, 10);
  late SubmissionSink sink;
  final started = DateTime.utc(2026, 12, 3, 9, 30);

  SubmissionSink makeSink() =>
      SubmissionSink(db: db, outbox: outbox, now: () => now);

  setUp(() async {
    db = await FfiDbOpener().open('sink');
    outbox = Outbox(db);
    now = DateTime.utc(2026, 12, 3, 10);
    sink = makeSink();
  });
  tearDown(() => db.close());

  Future<List<Map<String, dynamic>>> rows() async => [
    for (final e in await outbox.pending())
      if (e.type == 'exam_result.submit') e.payloadMap,
  ];

  Future<bool> snap(
    SnapshotStatus st,
    List<Answer> a, {
    String student = _s1,
    int attempt = 0,
    SubmissionSink? using,
  }) => (using ?? sink).snapshot(
    _exam,
    student,
    attempt,
    st,
    a,
    startedAt: started,
    submittedAt: st == SnapshotStatus.inProgress ? null : now,
    timeTakenSeconds: st == SnapshotStatus.inProgress ? null : 600,
  );

  test(
    'revisions run 0, 1, 2 and every payload passes the strict schema',
    () async {
      await snap(SnapshotStatus.inProgress, [
        const Answer(questionId: _q1, selectedOption: 1),
      ]);
      now = now.add(const Duration(seconds: 61));
      await snap(SnapshotStatus.inProgress, [
        const Answer(questionId: _q1, selectedOption: 1),
        const Answer(questionId: _q2, numericAnswer: '5'),
      ]);
      await snap(SnapshotStatus.submitted, [
        const Answer(questionId: _q1, selectedOption: 1),
        const Answer(questionId: _q2, numericAnswer: '5'),
      ]);
      final r = await rows();
      // The unsent in_progress rows were replaced by the final snapshot, which
      // holds every answer; revisions 0 and 1 were given and never reused.
      expect([for (final p in r) p['revision']], [2]);
      expect([for (final p in r) p['status']], ['submitted']);
      for (final p in r) {
        kFakeCommandSchemas['exam_result.submit']!(p, 'payload');
      }
      expect(r.last['startedAt'], isNotNull);
    },
  );

  test('final statuses always enqueue, with revisions 0, 1, 2', () async {
    await snap(SnapshotStatus.blocked, [], attempt: 0);
    await snap(SnapshotStatus.submitted, [
      const Answer(questionId: _q1, selectedOption: 0),
    ]);
    await snap(SnapshotStatus.timedOut, [
      const Answer(questionId: _q1, selectedOption: 0),
    ]);
    final r = await rows();
    expect([for (final p in r) p['revision']], [0, 1, 2]);
    expect(
      [for (final p in r) p['status']],
      ['blocked', 'submitted', 'timed_out'],
    );
    for (final p in r) {
      kFakeCommandSchemas['exam_result.submit']!(p, 'payload');
    }
  });

  test(
    'in_progress: at most once per 60 s and only when the answers changed',
    () async {
      const a1 = [Answer(questionId: _q1, selectedOption: 1)];
      expect(await snap(SnapshotStatus.inProgress, a1), isTrue);
      now = now.add(const Duration(seconds: 61));
      // Same answers: nothing.
      expect(await snap(SnapshotStatus.inProgress, a1), isFalse);
      // Changed but inside 60 s of the last one: nothing.
      const a2 = [Answer(questionId: _q1, selectedOption: 2)];
      expect(await snap(SnapshotStatus.inProgress, a2), isTrue);
      now = now.add(const Duration(seconds: 30));
      const a3 = [Answer(questionId: _q1, selectedOption: 3)];
      expect(await snap(SnapshotStatus.inProgress, a3), isFalse);
      now = now.add(const Duration(seconds: 31));
      expect(await snap(SnapshotStatus.inProgress, a3), isTrue);
      // Another student has a clock of their own.
      expect(await snap(SnapshotStatus.inProgress, a1, student: _s2), isTrue);
    },
  );

  test(
    'a newer in_progress supersedes the unsent one; a sent one is never touched',
    () async {
      await snap(SnapshotStatus.inProgress, [
        const Answer(questionId: _q1, selectedOption: 0),
      ]);
      // The engine sends it.
      await db.update(LocalTables.outbox, {
        'sent_at': now.millisecondsSinceEpoch,
      });
      now = now.add(const Duration(seconds: 61));
      await snap(SnapshotStatus.inProgress, [
        const Answer(questionId: _q1, selectedOption: 1),
      ]);
      now = now.add(const Duration(seconds: 61));
      await snap(SnapshotStatus.inProgress, [
        const Answer(questionId: _q1, selectedOption: 2),
      ]);
      final r = await rows();
      // revision 0 was sent (kept), 1 was unsent and superseded by 2.
      expect([for (final p in r) p['revision']], [0, 2]);
    },
  );

  test(
    'the revision continues after a restart (a new sink on the same database)',
    () async {
      await snap(SnapshotStatus.submitted, [
        const Answer(questionId: _q1, selectedOption: 1),
      ]);
      await snap(SnapshotStatus.submitted, [
        const Answer(questionId: _q1, selectedOption: 2),
      ]);
      final restarted = makeSink();
      await snap(SnapshotStatus.submitted, [
        const Answer(questionId: _q1, selectedOption: 3),
      ], using: restarted);
      expect([for (final p in await rows()) p['revision']], [0, 1, 2]);
      final state = await db.query(LocalTables.lanExamState);
      expect(state, hasLength(1));
      expect(state.first['data'], contains('$_s1|0'));
      // A retake is a new attempt and counts from 0 again.
      await snap(SnapshotStatus.submitted, [], attempt: 1, using: restarted);
      expect((await rows()).last['revision'], 0);
    },
  );

  test('startedAt is never null and an attempt over 20 is refused', () async {
    await snap(SnapshotStatus.submitted, []);
    expect(
      (await rows()).single['startedAt'],
      matches(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$'),
    );
    expect(
      () => snap(SnapshotStatus.submitted, [], attempt: 21),
      throwsArgumentError,
    );
  });

  test(
    'photo ids are listed (distinct, at most 10) for the upload queue',
    () async {
      const p1 = '00000000-0000-4000-8000-0000000000d1';
      await snap(SnapshotStatus.submitted, [
        const Answer(questionId: _q1, textAnswer: 'حل', photoIds: [p1, p1]),
      ]);
      final a = ((await rows()).single['answers'] as List).single as Map;
      expect(a['photoIds'], [p1]);
      kFakeCommandSchemas['exam_result.submit']!(
        (await rows()).single,
        'payload',
      );
    },
  );

  group('final snapshots are not enqueued twice', () {
    const a = [Answer(questionId: _q1, selectedOption: 1)];

    test('an identical final snapshot is a no-op', () async {
      expect(await snap(SnapshotStatus.submitted, a), isTrue);
      expect(await snap(SnapshotStatus.submitted, a), isFalse);
      expect(await snap(SnapshotStatus.submitted, a), isFalse);
      expect([for (final p in await rows()) p['revision']], [0]);
    });

    test('concurrent identical finals leave one row', () async {
      final r = await Future.wait([
        snap(SnapshotStatus.submitted, a),
        snap(SnapshotStatus.submitted, a),
        snap(SnapshotStatus.submitted, a),
      ]);
      expect(r.where((x) => x), hasLength(1));
      expect(await rows(), hasLength(1));
    });

    test('a changed answer or status still enqueues', () async {
      await snap(SnapshotStatus.timedOut, a);
      expect(
        await snap(SnapshotStatus.timedOut, const [
          Answer(questionId: _q1, selectedOption: 0),
        ]),
        isTrue,
      );
      expect(await snap(SnapshotStatus.submitted, a), isTrue);
      expect([for (final p in await rows()) p['revision']], [0, 1, 2]);
    });

    test('the fingerprint survives a restart (new sink, same db)', () async {
      await snap(SnapshotStatus.submitted, a);
      final again = makeSink();
      expect(await snap(SnapshotStatus.submitted, a, using: again), isFalse);
      expect(await rows(), hasLength(1));
    });

    test(
      'a later non-final snapshot lets the same final go out again',
      () async {
        await snap(SnapshotStatus.blocked, a);
        now = now.add(const Duration(seconds: 61));
        await snap(SnapshotStatus.inProgress, const [
          Answer(questionId: _q1, selectedOption: 2),
        ]);
        expect(await snap(SnapshotStatus.blocked, a), isTrue);
      },
    );

    test('a failed enqueue records nothing, so the retry goes out', () async {
      // Closing the outbox table makes enqueue fail; restore it afterwards.
      await db.execute('ALTER TABLE ${LocalTables.outbox} RENAME TO ob_tmp');
      await expectLater(snap(SnapshotStatus.submitted, a), throwsA(anything));
      await db.execute('ALTER TABLE ob_tmp RENAME TO ${LocalTables.outbox}');
      expect(await snap(SnapshotStatus.submitted, a), isTrue);
    });
  });
}
