import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/data/sync/sync_engine.dart';

import 'harness.dart';

const _post = 'POST /sync/commands';

List<dynamic> _cmds(String body) =>
    (jsonDecode(body) as Map)['commands'] as List;

void main() {
  late Harness h;
  setUp(() async => h = await Harness.create());
  tearDown(() => h.db.close());

  Future<List<String>> three() async => [
    for (var i = 0; i < 3; i++)
      await h.outbox.enqueue('student.create', studentPayload(i)),
  ];

  test('3 queued commands are sent in order, the outbox empties, effects stay', () async {
    final ids = await three();
    final r = await h.engine.flush();
    expect(r.applied, 3);
    expect(r.needsReset, isFalse);
    expect(await h.outbox.count(), 0);
    expect(h.fake.sync.recorded.map((c) => c.commandId), ids);
    expect(await h.effects(), 3);
    final acked = await h.db.query(LocalTables.ackedCommands);
    expect(acked.map((a) => a['command_id']), ids);
    expect(acked.every((a) => (a['ack_seq']! as int) > 0), isTrue);
    expect(h.fake.commandBodies, hasLength(1));
  });

  test('retryFromIndex(1) keeps entries 2 and 3; the resend is byte-identical', () async {
    final ids = await three();
    h.fake.retryFromIndex(1);
    final r = await h.engine.flush();
    expect(r.applied, 1);
    expect(r.retried, 1);
    expect(r.retryAfter, const Duration(seconds: 2));
    final left = await h.outbox.pending();
    expect(left.map((e) => e.commandId), ids.sublist(1));
    expect(left.every((e) => e.attempts <= 1), isTrue);
    expect((await h.engine.flush()).applied, 2);
    final first = _cmds(h.fake.commandBodies[0]);
    final second = _cmds(h.fake.commandBodies[1]);
    expect(jsonEncode(second), jsonEncode(first.sublist(1)));
    expect(await h.outbox.count(), 0);
  });

  test('a 500 after applying resends the identical batch: one application, one replay', () async {
    await three();
    h.fake.failNextCommands(500, afterApplying: true);
    final r1 = await h.engine.flush();
    expect(r1.error, isNotNull);
    expect(r1.authRequired, isFalse);
    expect(await h.outbox.count(), 3);
    final r2 = await h.engine.flush();
    expect(r2.applied, 3);
    expect(h.fake.sync.recorded, hasLength(3));
    expect(h.fake.commandBodies[0], h.fake.commandBodies[1]);
  });

  test('backoff doubles per failure to a 300 s cap and resets after success', () async {
    await three();
    h.fake.setOffline(true);
    final waits = <Duration?>[];
    for (var i = 0; i < 12; i++) {
      waits.add((await h.engine.flush()).retryAfter);
    }
    expect(waits.first, const Duration(seconds: 2));
    expect(waits[1], const Duration(seconds: 4));
    expect(waits.last, const Duration(seconds: 300));
    h.fake.setOffline(false);
    await h.engine.flush();
    await h.outbox.enqueue('student.create', studentPayload(9));
    h.fake.setOffline(true);
    expect((await h.engine.flush()).retryAfter, const Duration(seconds: 2));
  });

  test('offline never drops, never logs out, never counts attempts', () async {
    await three();
    h.fake.setOffline(true);
    for (var i = 0; i < 5; i++) {
      final r = await h.engine.flush();
      expect(r.authRequired, isFalse);
    }
    final left = await h.outbox.pending();
    expect(left, hasLength(3));
    expect(left.every((e) => e.attempts == 0), isTrue);
    expect(h.engine.currentStatus().then((s) => s.lastError), completion(isNotNull));
  });

  test('a timeout keeps the batch and resends it', () async {
    await three();
    h.fake.failNext(route: _post, throwError: TimeoutException('slow'));
    final r = await h.engine.flush();
    expect(r.error, isNotNull);
    expect(r.authRequired, isFalse);
    expect(await h.outbox.count(), 3);
    expect((await h.engine.flush()).applied, 3);
  });

  test('429 backs off and keeps the batch', () async {
    await three();
    h.fake.failNext(route: _post, status: 429);
    final r = await h.engine.flush();
    expect(r.retryAfter, const Duration(seconds: 2));
    expect(await h.outbox.count(), 3);
    expect((await h.engine.flush()).applied, 3);
  });

  test('a 413 splits the batch in half', () async {
    await three();
    h.fake.failNext(route: _post, status: 413);
    final r = await h.engine.flush();
    expect(r.applied, 3);
    expect(h.fake.commandBodies, hasLength(2));
    expect(_cmds(h.fake.commandBodies[0]), hasLength(1));
    expect(_cmds(h.fake.commandBodies[1]), hasLength(2));
  });

  test('a 413 on a single command quarantines it', () async {
    await h.outbox.enqueue('student.create', studentPayload(1));
    h.fake.failNext(route: _post, status: 413);
    final r = await h.engine.flush();
    expect(r.quarantined, 1);
    expect((await h.outbox.pending()).single.quarantined, isTrue);
  });

  test('a single command that always gets 400 is quarantined, logged, later ones go', () async {
    final ids = await three();
    h.hooks.badCommandId = ids[1];
    final r = await h.engine.flush();
    expect(r.quarantined, 1);
    expect(r.applied, 2);
    expect(r.needsReset, isTrue);
    expect((await h.outbox.pending()).single.commandId, ids[1]);
    expect((await h.outbox.pending()).single.quarantined, isTrue);
    expect((await h.log()).where((l) => l['status'] == 'quarantined'), hasLength(1));
    expect((await h.engine.currentStatus()).quarantined, 1);
    expect(h.fake.sync.recorded.map((c) => c.commandId), [ids[0], ids[2]]);
  });

  test('P3-QUAR: valid payments + one malformed command: only that one is quarantined', () async {
    final pay = {
      'studentId': FakeApi.ownerId,
      'month': '2026-09',
      'amount': '10.00',
    };
    final p1 = await h.outbox.enqueue('payment.record', pay);
    final bad = await h.outbox.enqueue('student.create', studentPayload(1));
    final p2 = await h.outbox.enqueue('payment.record', {...pay, 'amount': '20.00'});
    final p3 = await h.outbox.enqueue('payment.record', {...pay, 'amount': '30.00'});
    h.hooks.badCommandId = bad;
    final r = await h.engine.flush();
    expect(r.quarantined, 1);
    expect(r.applied + r.rejected, 3);
    final left = await h.outbox.pending();
    expect(left.single.commandId, bad);
    final sentIds = h.fake.commandBodies
        .expand((b) => _cmds(b))
        .map((c) => c['commandId'])
        .toSet();
    expect(sentIds, containsAll([p1, p2, p3]));
    final st = await h.engine.currentStatus();
    expect(st.quarantinedByType, {'student.create': 1});
  });

  test('a quarantined payment.record is visible by type', () async {
    final id = await h.outbox.enqueue('payment.record', {'x': 1});
    h.hooks.badCommandId = id;
    await h.engine.flush();
    final st = await h.engine.currentStatus();
    expect(st.quarantinedByType, {'payment.record': 1});
  });

  test('release() resends a quarantined command; a restart does not without it', () async {
    final id = await h.outbox.enqueue('student.create', studentPayload(1));
    h.hooks.badCommandId = id;
    await h.engine.flush();
    expect((await h.outbox.pending()).single.quarantined, isTrue);
    h.hooks.badCommandId = null;
    // "Restart": new Outbox and engine over the same database.
    final o2 = Outbox(h.db, specs: testSpecs(), now: () => h.fake.now);
    final e2 = SyncEngine(
      outbox: o2,
      db: h.db,
      api: h.api,
      photos: h.photos,
    );
    final before = h.fake.commandBodies.length;
    await e2.flush();
    expect(h.fake.commandBodies.length, before);
    await o2.release(id);
    final e = (await o2.pending()).single;
    expect(e.quarantined, isFalse);
    expect(e.attempts, 0);
    final r = await e2.flush();
    expect(r.applied, 1);
    expect(await o2.count(), 0);
  });

  test('I2: a result list that does not match the batch is a transport failure, resent', () async {
    final ids = await three();
    h.hooks.rewrite = (b) => {
      ...b,
      'results': (b['results'] as List).sublist(0, 2),
    };
    var r = await h.engine.flush();
    expect(r.error, 'result_mismatch');
    expect(r.retryAfter, const Duration(seconds: 2));
    expect(await h.outbox.count(), 3);
    h.hooks.rewrite = (b) => {
      ...b,
      'results': [
        for (final x in b['results'] as List)
          {...(x as Map<String, dynamic>), 'commandId': ids[0]},
      ],
    };
    r = await h.engine.flush();
    expect(r.error, 'result_mismatch');
    expect(await h.outbox.count(), 3);
    h.hooks.rewrite = null;
    expect((await h.engine.flush()).applied, 3);
    expect(h.fake.sync.recorded, hasLength(3));
  });

  test('P3-BLOCK: 5 identical permanent 4xx set blockedPermanent; nothing dropped; cleared on success', () async {
    await three();
    for (var i = 0; i < 4; i++) {
      h.fake.failNext(route: _post, status: 403);
      final r = await h.engine.flush();
      expect(r.retryAfter, isNotNull);
      expect((await h.engine.currentStatus()).blockedPermanent, isFalse);
    }
    h.fake.failNext(route: _post, status: 403);
    await h.engine.flush();
    expect((await h.engine.currentStatus()).blockedPermanent, isTrue);
    expect(await h.outbox.count(), 3);
    expect((await h.outbox.pending()).every((e) => !e.quarantined), isTrue);
    expect((await h.engine.flush()).applied, 3);
    expect((await h.engine.currentStatus()).blockedPermanent, isFalse);
  });

  test('a different permanent code restarts the count', () async {
    await three();
    for (final code in [403, 403, 403, 404, 403, 403]) {
      h.fake.failNext(route: _post, status: code);
      await h.engine.flush();
    }
    expect((await h.engine.currentStatus()).blockedPermanent, isFalse);
  });

  test('two concurrent flush() calls send once, in order', () async {
    final ids = await three();
    final a = h.engine.flush();
    final b = h.engine.flush();
    final ra = await a;
    final rb = await b;
    expect(identical(ra, rb), isTrue);
    expect(h.fake.commandBodies, hasLength(1));
    expect(h.fake.sync.recorded.map((c) => c.commandId), ids);
  });

  test('a command enqueued while a flush runs is sent by the same flush', () async {
    await three();
    final f = h.engine.flush();
    final late = await h.outbox.enqueue('student.create', studentPayload(8));
    await f;
    expect(await h.outbox.count(), 0);
    expect(h.fake.sync.recorded.map((c) => c.commandId), contains(late));
  });

  test('an entry 91 days old expires and is never sent; a sent one too; payment.record is exempt', () async {
    final old = h.fake.now.subtract(const Duration(days: 91));
    final a = await h.outbox.enqueue('student.create', studentPayload(1), now: old);
    final b = await h.outbox.enqueue('student.create', studentPayload(2), now: old);
    await h.db.update(LocalTables.outbox, {'sent_at': 5},
        where: 'command_id = ?', whereArgs: [b]);
    final p = await h.outbox.enqueue(
      'payment.record',
      {
        'studentId': FakeApi.ownerId,
        'month': '2026-09',
        'amount': '10.00',
      },
      now: old,
    );
    final r = await h.engine.flush();
    expect(r.expired, 2);
    expect(r.needsReset, isTrue);
    final sent = _cmds(h.fake.commandBodies.single).map((c) => c['commandId']);
    expect(sent, [p]);
    expect(sent, isNot(contains(a)));
    final log = {for (final l in await h.log()) l['command_id']: l['status']};
    expect(log[a], 'expired');
    expect(log[b], 'expired');
  });

  test('a rejected forbidden lands in command_log and is shown as unacknowledged', () async {
    final fake = FakeApi();
    fake.addStaff(email: 'a@x.test', password: 'pw-123456', perms: const []);
    final hh = await Harness.create(
      fake: fake,
      email: 'a@x.test',
      password: 'pw-123456',
    );
    addTearDown(hh.db.close);
    final id = await hh.outbox.enqueue('student.create', studentPayload(1));
    final r = await hh.engine.flush();
    expect(r.rejected, 1);
    expect(r.needsReset, isTrue);
    expect(await hh.outbox.count(), 0);
    final log = (await hh.log()).single;
    expect(log['command_id'], id);
    expect(log['status'], 'rejected');
    expect(log['code'], 'forbidden');
    expect((await hh.engine.currentStatus()).rejectedUnacknowledged, 1);
    await hh.engine.acknowledgeRejected();
    expect((await hh.engine.currentStatus()).rejectedUnacknowledged, 0);
  });

  test('401 after the client refresh stops and waits; nothing is dropped', () async {
    await three();
    h.fake.failNext(route: _post, status: 401, times: 2);
    final r = await h.engine.flush();
    expect(r.authRequired, isTrue);
    expect(r.retryAfter, isNull);
    expect(await h.outbox.count(), 3);
    expect((await h.engine.flush()).applied, 3);
  });

  test('batches hold at most 100 commands and stay under 450000 bytes', () async {
    for (var i = 0; i < 120; i++) {
      await h.outbox.enqueue('student.create', studentPayload(i));
    }
    await h.engine.flush();
    expect(h.fake.commandBodies.map((b) => _cmds(b).length), [100, 20]);
    expect(h.fake.commandBodies.every((b) => utf8.encode(b).length < 450000), isTrue);
    // Big payloads: the cut falls on bytes before the 100 limit.
    for (var i = 0; i < 30; i++) {
      await h.outbox.enqueue('student.create', {
        ...studentPayload(i),
        'notes': 'ن' * 9000,
      });
    }
    h.fake.commandBodies.clear();
    await h.engine.flush();
    expect(h.fake.commandBodies.length, greaterThan(1));
    expect(h.fake.commandBodies.every((b) => utf8.encode(b).length <= 450000), isTrue);
  });

  group('unrecognised status', () {
    test('is counted, then quarantined after the 3rd answer, never looped', () async {
      final id = await h.outbox.enqueue('student.create', studentPayload(1));
      h.hooks.rewrite = (b) => {
        ...b,
        'results': [
          for (final r in b['results'] as List)
            {...(r as Map<String, dynamic>), 'status': 'deferred_v9'},
        ],
      };
      var r = await h.engine.flush();
      expect(r.quarantined, 0);
      expect((await h.outbox.pending()).single.attempts, 1);
      expect((await h.outbox.pending()).single.rawStatus, 'deferred_v9');
      r = await h.engine.flush();
      expect((await h.outbox.pending()).single.attempts, 2);
      r = await h.engine.flush();
      expect(r.quarantined, 1);
      expect(r.needsReset, isTrue);
      final e = (await h.outbox.pending()).single;
      expect(e.quarantined, isTrue);
      expect(e.attempts, 3);
      expect(e.lastError, contains('deferred_v9'));
      expect((await h.engine.currentStatus()).quarantined, 1);
      final before = h.fake.requests.where((x) => x == _post).length;
      await h.engine.flush();
      expect(h.fake.requests.where((x) => x == _post).length, before);
      final log = (await h.log()).single;
      expect(log['command_id'], id);
      expect(log['code'], 'unrecognized_status');
    });

    test('a retry answer counts an attempt; unrelated POSTs do not', () async {
      await h.outbox.enqueue('student.create', studentPayload(1));
      h.fake.failNextCommands(503);
      await h.engine.flush();
      expect((await h.outbox.pending()).single.attempts, 0);
      h.fake.retryFromIndex(0);
      await h.engine.flush();
      expect((await h.outbox.pending()).single.attempts, 1);
    });
  });

  test('onResult runs inside the ack transaction', () async {
    final specs = testSpecs();
    var seen = '';
    specs['student.create'] = CommandSpec(
      type: 'student.create',
      labelAr: 'x',
      applyLocal: specs['student.create']!.applyLocal,
      onResult: (tx, p, r) async => seen = r.commandId,
    );
    final hh = await Harness.create(specs: specs);
    addTearDown(hh.db.close);
    final id = await hh.outbox.enqueue('student.create', studentPayload(1));
    await hh.engine.flush();
    expect(seen, id);
  });

  test('status stream reports pending and sending', () async {
    final seen = <SyncStatus>[];
    final sub = h.engine.status.listen(seen.add);
    await three();
    await h.engine.flush();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(seen.any((s) => s.sending), isTrue);
    expect(seen.last.pending, 0);
    expect(seen.any((s) => s.pending == 3), isTrue);
  });

  group('photos', () {
    const exam = '0193a1b2-0000-7000-8000-000000000501';
    const student = '0193a1b2-0000-7000-8000-000000000101';
    const photoA = '0193a1b2-0000-7000-8000-00000000f001';
    const photoB = '0193a1b2-0000-7000-8000-00000000f002';

    Future<void> seed() async {
      h.fake.seedEntity('students', {'id': student, 'name': 'ي'});
      h.fake.seedEntity('exams', {'id': exam, 'groupId': null, 'title': 't'});
      for (final p in [photoA, photoB]) {
        await h.db.insert(LocalTables.answerPhotos, {
          'photo_id': p,
          'exam_id': exam,
          'student_id': student,
          'bytes': Uint8List.fromList([1, 2, 3, 4]),
          'content_type': 'image/jpeg',
          'uploaded': 0,
        });
      }
    }

    test('drain uploads with the returned headers and marks the rows', () async {
      await seed();
      expect(await h.photos.isUploaded(photoA), isFalse);
      expect(await h.photos.drain(), 2);
      expect(await h.photos.isUploaded(photoA), isTrue);
      expect(h.fake.uploads, hasLength(2));
      expect(await h.photos.drain(), 0);
    });

    test('a failed PUT leaves the row for the next drain', () async {
      await seed();
      h.fake.failNext(route: '/o/*', status: 500);
      expect(await h.photos.drain(), 1);
      expect(await h.photos.drain(), 1);
      expect(h.fake.uploads, hasLength(2));
    });

    test('P3-PHOTO: a payment queued behind a stuck photo command is still sent; the stuck one is kept and surfaced after 10 tries', () async {
      await seed();
      final stuck = await h.outbox.enqueue('student.create', {
        ...studentPayload(2),
        'photoIds': [photoA],
      });
      final pay = await h.outbox.enqueue('payment.record', {
        'studentId': FakeApi.ownerId,
        'month': '2026-09',
        'amount': '10.00',
      });
      for (var i = 0; i < 10; i++) {
        h.fake.failNext(route: '/exams/*', status: 503);
        h.fake.failNext(route: '/exams/*', status: 503);
        final r = await h.engine.flush();
        expect(r.blockedOnPhotos, isTrue);
      }
      final sent = h.fake.commandBodies
          .expand((b) => _cmds(b))
          .map((c) => c['commandId']);
      expect(sent, [pay]);
      expect((await h.outbox.pending()).single.commandId, stuck);
      expect((await h.engine.currentStatus()).stuckPhotos, 1);
    });

    test('a command naming un-uploaded photos is held while later photo-free commands go', () async {
      await seed();
      final first = await h.outbox.enqueue('student.create', studentPayload(1));
      await h.outbox.enqueue('student.create', {
        ...studentPayload(2),
        'photoIds': [photoA],
      });
      final last = await h.outbox.enqueue('student.create', studentPayload(3));
      // Uploads fail (server down for signed URLs): the gate holds.
      h.fake.failNext(route: '/exams/*', status: 503);
      final r = await h.engine.flush();
      expect(r.blockedOnPhotos, isTrue);
      expect(
        h.fake.commandBodies.expand((b) => _cmds(b)).map((c) => c['commandId']),
        [first, last],
      );
      expect((await h.outbox.pending()).length, 1);
      // Next flush drains, then sends the held one.
      final r2 = await h.engine.flush();
      expect(r2.blockedOnPhotos, isFalse);
      expect(await h.outbox.count(), 0);
    });
  });
}
