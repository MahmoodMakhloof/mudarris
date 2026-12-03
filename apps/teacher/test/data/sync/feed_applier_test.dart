import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/data/sync/sync_coordinator.dart';
import 'package:mudarris_teacher/data/sync/sync_engine.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'harness.dart';

/// Specs that project into the real `students` / `payment_events` tables the way the
/// feature tasks do (pending = 1, pending_command_id = the command).
Map<String, CommandSpec> feedSpecs() {
  final students = feedTableFor('students')!;
  final events = feedTableFor('payment_events')!;
  return {
    'student.create': CommandSpec(
      type: 'student.create',
      labelAr: 'طالب جديد',
      applyLocal: (tx, p, id) async {
        await tx.insert(
          students.table,
          students.toRow(
            p['id']! as String,
            {...p, 'status': 'active'},
            pending: true,
            pendingCommandId: id,
          ),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      },
    ),
    'student.patch': CommandSpec(
      type: 'student.patch',
      labelAr: 'تعديل طالب',
      applyLocal: (tx, p, id) async {
        final sid = p['id']! as String;
        final rows = await tx.query(
          students.table,
          where: 'id = ?',
          whereArgs: [sid],
        );
        if (rows.isEmpty) return;
        final data = {
          ...students.decodeData(rows.first),
          ...(p['fields']! as Map).cast<String, dynamic>(),
        };
        await tx.insert(
          students.table,
          students.toRow(sid, data, pending: true, pendingCommandId: id),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      },
    ),
    'payment.record': CommandSpec(
      type: 'payment.record',
      labelAr: 'دفعة',
      applyLocal: (tx, p, id) async {
        // P3-8 a: never overwrite an authoritative row.
        await tx.insert(
          events.table,
          events.toRow(
            id,
            {'id': id, 'amount': p['amount'], 'kind': 'payment'},
            pending: true,
            pendingCommandId: id,
          ),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      },
    ),
  };
}

/// A `SyncApi` that answers `changes` from a script.
class ScriptedApi extends SyncApi {
  ScriptedApi()
    : super(
        ApiClient(
          baseUrl: Uri.parse('http://scripted.test'),
          http: FakeApi().client,
        ),
      );

  final List<Object> script = [];
  final List<int> afters = [];

  @override
  Future<ChangesPage> changes({required int after, int limit = 500}) async {
    afters.add(after);
    final next = script.removeAt(0);
    if (next is Exception) throw next;
    return next as ChangesPage;
  }
}

ChangesPage page(
  List<Map<String, Object?>> changes, {
  required int next,
  bool hasMore = false,
  String perms = 'p1',
}) => ChangesPage.fromJson({
  'changes': changes,
  'next': next,
  'hasMore': hasMore,
  'permsKey': perms,
});

Map<String, Object?> up(
  int seq,
  String entity,
  String id,
  Map<String, Object?> data,
) => {'seq': seq, 'entity': entity, 'id': id, 'op': 'upsert', 'data': data};

void main() {
  late Harness h;
  late FeedApplier applier;

  setUp(() async {
    h = await Harness.create(specs: feedSpecs());
    applier = FeedApplier(db: h.db, api: h.api, outbox: h.outbox);
  });
  tearDown(() => h.db.close());

  Future<Map<String, Object?>?> student(String id) async {
    final r = await h.db.query('students', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : r.first;
  }

  Future<String?> state(String key) async {
    final r = await h.db.query(
      LocalTables.syncState,
      where: 'key = ?',
      whereArgs: [key],
    );
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  Map<String, dynamic> dataOf(Map<String, Object?> row) =>
      (jsonDecode(row['data']! as String) as Map).cast<String, dynamic>();

  test(
    'Review Focus 2: B patches, A has a pending patch, A pulls -> both changes, pending; after flush+pull not pending',
    () async {
      final sid = h.fake.seedEntity('students', {
        'id': newId(),
        'name': 'سلمى',
        'phone': '01011111111',
      });
      await applier.pullAll();
      expect(dataOf((await student(sid))!)['name'], 'سلمى');

      // Device B renames the student on the server.
      await h.api.postCommands([
        Command(
          commandId: newId(),
          type: 'student.patch',
          payload: {
            'id': sid,
            'fields': {'name': 'سلمى علي'},
          },
          clientTs: '2026-12-01T09:30:00+02:00',
        ),
      ]);
      // Device A, offline, queued a phone change.
      await h.outbox.enqueue('student.patch', {
        'id': sid,
        'fields': {'phone': '01022222222'},
      });
      expect((await student(sid))!['pending'], 1);

      await applier.pullAll();
      final row = (await student(sid))!;
      expect(dataOf(row)['name'], 'سلمى علي', reason: "B's change");
      expect(dataOf(row)['phone'], '01022222222', reason: "A's pending change");
      expect(row['pending'], 1);

      expect((await h.engine.flush()).applied, 1);
      await applier.pullAll();
      final done = (await student(sid))!;
      expect(done['pending'], 0);
      expect(dataOf(done)['name'], 'سلمى علي');
      expect(dataOf(done)['phone'], '01022222222');
    },
  );

  test(
    'pages are applied in order while hasMore; cursor and perms_key are stored',
    () async {
      for (var i = 0; i < 5; i++) {
        h.fake.seedEntity('students', {'id': newId(), 'name': 'طالب $i'});
      }
      final small = FeedApplier(
        db: h.db,
        api: h.api,
        outbox: h.outbox,
        pageLimit: 2,
      );
      final r = await small.pullAll();
      expect(r.pages, 3);
      expect(
        Sqflite.firstIntValue(
          await h.db.rawQuery('SELECT count(*) FROM students'),
        ),
        5,
      );
      expect(await state(SyncStateKeys.cursor), '${h.fake.sync.head}');
      expect(await state(SyncStateKeys.permsKey), isNotNull);
      expect(await small.cursor(), h.fake.sync.head);
    },
  );

  test(
    'a permsKey change wipes the feed rows, keeps the outbox and re-projects it',
    () async {
      final sid = h.fake.seedEntity('students', {'id': newId(), 'name': 'منى'});
      await applier.pullAll();
      await h.outbox.enqueue('student.patch', {
        'id': sid,
        'fields': {'name': 'منى محمد'},
      });
      final cmd = (await h.outbox.pending()).single.commandId;
      h.fake.setPermsKey('another-key');
      final r = await applier.pullAll();
      expect(r.reset, isTrue);
      expect(await h.outbox.count(), 1);
      final row = (await student(sid))!;
      expect(row['pending'], 1);
      expect(row['pending_command_id'], cmd);
      expect(dataOf(row)['name'], 'منى محمد');
      expect(await state(SyncStateKeys.permsKey), 'another-key');
    },
  );

  test('a permsKey change drops rows the server no longer shows', () async {
    final scripted = ScriptedApi();
    final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
    scripted.script.addAll([
      page([
        up(1, 'students', 'aaaa', {'name': 'x'}),
      ], next: 1),
      // The role lost view access: the next page has a new key and no rows.
      page([], next: 1, perms: 'p2'),
      page([], next: 1, perms: 'p2'),
    ]);
    await a.pullAll();
    expect(await student('aaaa'), isNotNull);
    final r = await a.pullAll();
    expect(r.reset, isTrue);
    expect(await student('aaaa'), isNull);
    expect(scripted.afters, [0, 1, 0]);
  });

  test('cursor_ahead resets the cursor to 0 and pulls again', () async {
    h.fake.seedEntity('students', {'id': newId(), 'name': 'a'});
    await applier.pullAll();
    h.fake.resetServer();
    final r = await applier.pullAll();
    expect(r.reset, isTrue);
    expect(await applier.cursor(), h.fake.sync.head);
    expect(
      Sqflite.firstIntValue(
        await h.db.rawQuery('SELECT count(*) FROM students'),
      ),
      1,
    );
  });

  test('cursor_ahead on a fresh cursor 0 is not swallowed in a loop', () async {
    final scripted = ScriptedApi();
    final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
    scripted.script.addAll([
      const CursorAheadException(after: 0, message: 'x'),
      const CursorAheadException(after: 0, message: 'x'),
    ]);
    await expectLater(a.pullAll(), throwsA(isA<CursorAheadException>()));
  });

  test(
    'an unknown entity "widgets" is skipped and the cursor advances',
    () async {
      final scripted = ScriptedApi();
      final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
      scripted.script.add(
        page([
          up(1, 'widgets', 'w1', {'name': 'w'}),
          up(2, 'students', 'aaaa', {'name': 's'}),
        ], next: 2),
      );
      final r = await a.pullAll();
      expect(r.skippedUnknownEntity, 1);
      expect(r.applied, 1);
      expect(await a.cursor(), 2);
      expect(await student('aaaa'), isNotNull);
    },
  );

  test(
    'ChangeOp.unknown: nothing from the page is applied, the cursor stays, update_required is set and surfaced',
    () async {
      final scripted = ScriptedApi();
      final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
      scripted.script.addAll([
        page([
          up(1, 'students', 'aaaa', {'name': 's'}),
        ], next: 1),
        page([
          up(2, 'students', 'bbbb', {'name': 't'}),
          {
            'seq': 3,
            'entity': 'students',
            'id': 'cccc',
            'op': 'merge',
            'data': null,
          },
        ], next: 3),
      ]);
      await a.pullAll();
      final r = await a.pullAll();
      expect(r.updateRequired, isTrue);
      expect(await a.cursor(), 1);
      expect(await student('bbbb'), isNull);
      expect(await state(SyncStateKeys.updateRequired), isNotNull);
      expect((await h.engine.currentStatus()).updateRequired, isTrue);
      // Once the server answers with readable pages again, the state clears.
      scripted.script.add(
        page([
          up(3, 'students', 'dddd', {'name': 'u'}),
        ], next: 3),
      );
      await a.pullAll();
      expect(await state(SyncStateKeys.updateRequired), isNull);
      expect((await h.engine.currentStatus()).updateRequired, isFalse);
    },
  );

  test(
    'P3-8 b: after flush, a pull whose cursor reached ack_seq clears the acked pending row and acked_commands',
    () async {
      final id = newId();
      final sid = id;
      await h.outbox.enqueue('student.create', {
        'id': sid,
        'cardCode': 'ABCDEFGH',
        'name': 'جديد',
      });
      final cmd = (await h.outbox.pending()).single.commandId;
      final r = await h.engine.flush();
      expect(r.applied, 1);
      final ack =
          (await h.db.query(LocalTables.ackedCommands)).single['ack_seq']!
              as int;
      expect((await student(sid))!['pending'], 1);

      // The feed will not deliver the row (empty page up to the ack seq).
      final scripted = ScriptedApi();
      final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
      scripted.script.add(page([], next: ack - 1 < 0 ? 0 : ack - 1));
      await a.pullAll();
      if (ack - 1 >= 1) {
        expect(await student(sid), isNotNull, reason: 'cursor below ack_seq');
        expect(await h.db.query(LocalTables.ackedCommands), hasLength(1));
      }
      scripted.script.add(page([], next: ack));
      await a.pullAll();
      expect(await student(sid), isNull);
      expect(await h.db.query(LocalTables.ackedCommands), isEmpty);
      expect(cmd, isNotEmpty);
    },
  );

  test(
    'P3-8: the feed row replaces the acked projection when it is delivered',
    () async {
      await h.outbox.enqueue('student.create', {
        'id': newId(),
        'cardCode': 'ABCDEFGH',
        'name': 'جديد',
      });
      await h.engine.flush();
      await applier.pullAll();
      final rows = await h.db.query('students');
      expect(rows, hasLength(1));
      expect(rows.single['pending'], 0);
      expect(await h.db.query(LocalTables.ackedCommands), isEmpty);
    },
  );

  test(
    'money: a queued payment.record survives a reset and is re-projected (INSERT OR IGNORE)',
    () async {
      await h.outbox.enqueue('payment.record', {'amount': '150.00'});
      final cmd = (await h.outbox.pending()).single.commandId;
      final scripted = ScriptedApi();
      final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
      scripted.script.add(page([], next: 0));
      final r = await a.resetAndPull();
      expect(r.reset, isTrue);
      expect(await h.outbox.count(), 1);
      final ev = await h.db.query('payment_events');
      expect(ev.single['id'], cmd);
      expect(ev.single['pending'], 1);
      // An authoritative row with the same id is not overwritten by a re-projection.
      await h.db.update(
        'payment_events',
        {'pending': 0, 'pending_command_id': null},
        where: 'id = ?',
        whereArgs: [cmd],
      );
      scripted.script.add(page([], next: 0));
      await a.resetAndPull();
      expect(await h.outbox.count(), 1);
    },
  );

  group('N1: a pending feed reset is persisted until a swap succeeds', () {
    SyncCoordinator coordinatorOver(FeedApplier a, List<SendReport> flushes) =>
        SyncCoordinator(
          flush: () async =>
              flushes.isEmpty ? SendReport() : flushes.removeAt(0),
          pull: a.pullAll,
          resetAndPull: a.resetAndPull,
          cursor: a.cursor,
          markResetPending: a.markResetPending,
          resetPending: a.resetPending,
          flushDebounce: const Duration(milliseconds: 5),
        );

    Future<void> phantomPayment() async {
      await h.outbox.enqueue('payment.record', {'amount': '150.00'});
      final cmd = (await h.outbox.pending()).single.commandId;
      // The server rejected it: the outbox row is gone, the projection is not.
      await h.db.delete(LocalTables.outbox);
      expect((await h.db.query('payment_events')).single['id'], cmd);
    }

    test(
      'a reset whose fetch fails is retried on the next cycle, then cleans the phantom row and clears the flag',
      () async {
        await phantomPayment();
        final scripted = ScriptedApi()
          ..script.addAll([NetworkException('offline'), page([], next: 0)]);
        final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
        final c = coordinatorOver(a, [SendReport()..rejected = 1]);
        await c.start(); // its first cycle: the flush rejects, the fetch fails
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(await a.resetPending(), isTrue, reason: 'the fetch failed');
        expect(await h.db.query('payment_events'), hasLength(1));
        // The next plain cycle (no rejection in its flush) retries the reset.
        await c.syncNow();
        expect(await a.resetPending(), isFalse);
        expect(await h.db.query('payment_events'), isEmpty);
        expect(await state('needs_reset'), isNull);
        await c.dispose();
      },
    );

    test(
      'the flag survives re-creating the applier and the coordinator',
      () async {
        await phantomPayment();
        final failing = ScriptedApi()..script.add(NetworkException('offline'));
        final a1 = FeedApplier(db: h.db, api: failing, outbox: h.outbox);
        final c1 = coordinatorOver(a1, [SendReport()..rejected = 1]);
        await c1.start();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await c1.dispose();
        // "Restart": new objects over the same database.
        final ok = ScriptedApi()..script.add(page([], next: 0));
        final a2 = FeedApplier(db: h.db, api: ok, outbox: h.outbox);
        expect(await a2.resetPending(), isTrue);
        final c2 = coordinatorOver(a2, []);
        await c2.start();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(await a2.resetPending(), isFalse);
        expect(await h.db.query('payment_events'), isEmpty);
        await c2.dispose();
      },
    );

    test(
      'a successful reset clears the flag in the swap transaction',
      () async {
        await applier.markResetPending();
        expect(await applier.resetPending(), isTrue);
        final scripted = ScriptedApi()..script.add(page([], next: 0));
        final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
        await a.resetAndPull();
        expect(await state('needs_reset'), isNull);
        // A failing swap (reprojection cannot fail it, so break the transaction
        // itself) must leave the flag set.
        await a.markResetPending();
        scripted.script.add(NetworkException('offline'));
        await expectLater(a.resetAndPull(), throwsA(isA<NetworkException>()));
        expect(await a.resetPending(), isTrue);
      },
    );
  });

  test('resetAndPull wipes feed tables only, never local tables', () async {
    h.fake.seedEntity('students', {'id': newId(), 'name': 'a'});
    await applier.pullAll();
    await h.db.insert(LocalTables.localPrefs, {'key': 'keep', 'value': '1'});
    await applier.resetAndPull();
    expect(
      (await h.db.query(LocalTables.localPrefs, where: "key = 'keep'")),
      hasLength(1),
    );
  });

  test(
    'A-I2: a failed pull during a reset leaves the local rows in place',
    () async {
      final sid = h.fake.seedEntity('students', {'id': newId(), 'name': 'a'});
      await applier.pullAll();
      final cursorBefore = await applier.cursor();
      final scripted = ScriptedApi()..script.add(NetworkException('offline'));
      final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
      await expectLater(a.resetAndPull(), throwsA(isA<NetworkException>()));
      expect(await student(sid), isNotNull, reason: 'still visible offline');
      expect(await a.cursor(), cursorBefore);
    },
  );

  test(
    'A-I2: a reset is fetched first, then swapped in one go (multi-page)',
    () async {
      h.fake.seedEntity('students', {'id': newId(), 'name': 'old'});
      await applier.pullAll();
      final b = newId();
      final c = newId();
      final scripted = ScriptedApi()
        ..script.addAll([
          page(
            [
              up(1, 'students', b, {'id': b, 'name': 'b'}),
            ],
            next: 1,
            hasMore: true,
          ),
          NetworkException('dropped mid-way'),
        ]);
      final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
      await expectLater(a.resetAndPull(), throwsA(isA<NetworkException>()));
      expect((await h.db.query('students')), hasLength(1));
      expect(await student(b), isNull, reason: 'nothing swapped in half way');
      scripted.script.addAll([
        page(
          [
            up(1, 'students', b, {'id': b, 'name': 'b'}),
          ],
          next: 1,
          hasMore: true,
        ),
        page([
          up(2, 'students', c, {'id': c, 'name': 'c'}),
        ], next: 2),
      ]);
      final r = await a.resetAndPull();
      expect(r.reset, isTrue);
      expect(r.pages, 2);
      expect((await h.db.query('students')).map((e) => e['id']).toSet(), {
        b,
        c,
      });
      expect(await a.cursor(), 2);
    },
  );

  test(
    'A-I4: a throwing applyLocal on re-projection is isolated and quarantined',
    () async {
      var boom = false;
      final specs = {
        ...feedSpecs(),
        'student.patch': CommandSpec(
          type: 'student.patch',
          labelAr: 'تعديل طالب',
          applyLocal: (tx, p, id) async {
            if (boom) throw StateError('stale payload shape');
          },
        ),
      };
      final h2 = await Harness.create(specs: specs);
      addTearDown(h2.db.close);
      final a = FeedApplier(db: h2.db, api: h2.api, outbox: h2.outbox);
      final bad = await h2.outbox.enqueue('student.patch', {
        'id': 'x',
        'fields': {},
      });
      final sid = newId();
      final good = await h2.outbox.enqueue('student.create', {
        'id': sid,
        'cardCode': 'ABCDEFGH',
        'name': 'ok',
      });
      h2.fake.seedEntity('students', {'id': newId(), 'name': 'server'});
      boom = true;
      final r = await a.pullAll();
      expect(r.cursor, h2.fake.sync.head, reason: 'the cursor still advanced');
      expect(await a.cursor(), h2.fake.sync.head);
      final rows = await h2.db.query(LocalTables.outbox, orderBy: 'seq');
      final byId = {for (final e in rows) e['command_id']: e};
      expect(byId[bad]!['quarantined'], 1, reason: 'surfaced, not silent');
      expect(byId[good]!['quarantined'], 0);
      expect(
        (await h2.db.query(
          'students',
          where: 'id = ?',
          whereArgs: [sid],
        )).single['pending'],
        1,
        reason: 'the other command is still projected',
      );
      // The next page no longer trips over it.
      h2.fake.seedEntity('students', {'id': newId(), 'name': 'later'});
      await a.pullAll();
      expect(await a.cursor(), h2.fake.sync.head);
    },
  );

  test(
    'A-I1: a forced logout drop wipes the dropped commands projections and the cursor',
    () async {
      h.fake.seedEntity('students', {'id': newId(), 'name': 'server'});
      await applier.pullAll();
      final sid = newId();
      await h.outbox.enqueue('student.create', {
        'id': sid,
        'cardCode': 'ABCDEFGH',
        'name': 'phantom',
      });
      final pay = await h.outbox.enqueue('payment.record', {'amount': '5.00'});
      expect((await h.db.query('payment_events')).single['id'], pay);
      expect(await applier.cursor(), greaterThan(0));

      expect(await h.outbox.dropAllForLogout(h.fake.now), 2);

      expect(await h.db.query('payment_events'), isEmpty);
      expect(await student(sid), isNull);
      expect(await applier.cursor(), 0);
      // The same user signs back in: only the server's values come back.
      await applier.pullAll();
      expect(await h.db.query('payment_events'), isEmpty);
      expect(await student(sid), isNull);
      expect(await h.db.query('students'), hasLength(1));
    },
  );

  test('pullAll calls share one run at a time', () async {
    h.fake.seedEntity('students', {'id': newId(), 'name': 'a'});
    final rs = await Future.wait([applier.pullAll(), applier.pullAll()]);
    expect(rs, hasLength(2));
    expect(await applier.cursor(), h.fake.sync.head);
  });

  group('P3-REPROJ: quarantined entries on re-projection', () {
    Future<void> quarantine(String id) => h.db.update(
      LocalTables.outbox,
      {'quarantined': 1},
      where: 'command_id = ?',
      whereArgs: [id],
    );

    test(
      'a quarantined non-payment is absent after reset; once released it reappears',
      () async {
        final sid = newId();
        final id = await h.outbox.enqueue('student.create', {
          'id': sid,
          'cardCode': 'ABCDEFGH',
          'name': 'x',
        });
        await quarantine(id);
        final scripted = ScriptedApi()..script.add(page([], next: 0));
        final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
        await a.resetAndPull();
        expect(await student(sid), isNull);
        expect(await h.outbox.count(), 1, reason: 'kept in the outbox');
        await h.outbox.release(id);
        scripted.script.add(page([], next: 0));
        await a.resetAndPull();
        expect((await student(sid))!['pending'], 1);
      },
    );

    test('a quarantined payment.record stays visible as pending', () async {
      final id = await h.outbox.enqueue('payment.record', {'amount': '5.00'});
      await quarantine(id);
      final scripted = ScriptedApi()..script.add(page([], next: 0));
      final a = FeedApplier(db: h.db, api: scripted, outbox: h.outbox);
      await a.resetAndPull();
      final ev = await h.db.query('payment_events');
      expect(ev.single['id'], id);
      expect(ev.single['pending'], 1);
    });
  });

  test(
    'SyncEngine status unaffected: a clean DB reports updateRequired false',
    () async {
      expect((await h.engine.currentStatus()).updateRequired, isFalse);
      expect(h.engine, isA<SyncEngine>());
      expect(h.outbox, isA<Outbox>());
    },
  );
}
