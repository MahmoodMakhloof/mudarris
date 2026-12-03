import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/fake_sync.dart';
import '../../support/ffi_db_opener.dart';

void main() {
  late Database db;
  late Outbox outbox;
  late List<String> calls;
  late DbSyncControls controls;

  setUp(() async {
    sqfliteFfiInit();
    db = await FfiDbOpener().open('t1');
    final specs = {
      for (final t in ['payment.record', 'student.patch'])
        t: CommandSpec(type: t, labelAr: t, applyLocal: (tx, p, id) async {}),
    };
    outbox = Outbox(db, specs: specs);
    calls = [];
    controls = DbSyncControls(
      db: db,
      outbox: outbox,
      readStatus: () async => status(),
      statuses: const Stream.empty(),
      syncNow: () async {
        // At the moment of syncNow the command must already be released.
        final rows = await db.query(
          LocalTables.outbox,
          where: 'quarantined = 1',
        );
        calls.add('syncNow(quarantined=${rows.length})');
      },
      refreshStatus: () async => calls.add('refresh'),
    );
  });

  tearDown(() => db.close());

  Future<void> quarantine(String id) => db.update(
    LocalTables.outbox,
    {'quarantined': 1, 'last_error': 'validation_failed'},
    where: 'command_id = ?',
    whereArgs: [id],
  );

  test('retryQuarantined releases the command, then syncs', () async {
    final id = await outbox.enqueue('payment.record', {'amount': '10.00'});
    await quarantine(id);

    await controls.retryQuarantined(id);

    expect(calls, ['syncNow(quarantined=0)']);
    final row = (await db.query(LocalTables.outbox)).single;
    expect(row['quarantined'], 0);
    expect(row['attempts'], 0);
    expect(row['last_error'], isNull);
  });

  test(
    'the snapshot lists a quarantined payment first, keeps send order',
    () async {
      final a = await outbox.enqueue('student.patch', {'n': 1});
      final b = await outbox.enqueue('student.patch', {'n': 2});
      final p = await outbox.enqueue('payment.record', {'amount': '5.00'});
      final ok = await outbox.enqueue('student.patch', {'n': 3});
      await quarantine(a);
      await quarantine(b);
      await quarantine(p);

      final s = await controls.snapshot();
      expect(s.quarantined.map((c) => c.commandId), [p, a, b]);
      expect(s.pending.map((c) => c.commandId), [ok]);
    },
  );

  test('acknowledge hides the log entry and refreshes the status', () async {
    await db.insert(LocalTables.commandLog, {
      'command_id': 'c1',
      'type': 'payment.record',
      'payload': '{}',
      'status': 'rejected',
      'code': 'forbidden',
      'at': DateTime(2026, 12, 1).millisecondsSinceEpoch,
      'acknowledged': 0,
    });
    await db.insert(LocalTables.commandLog, {
      'command_id': 'c2',
      'type': 'student.patch',
      'payload': '{}',
      'status': 'dropped',
      'code': null,
      'at': 1,
      'acknowledged': 0,
    });
    var s = await controls.snapshot();
    expect(s.log.map((l) => l.commandId), [
      'c1',
    ], reason: 'dropped is audit only');
    expect(s.log.single.code, 'forbidden');

    await controls.acknowledge('c1');
    s = await controls.snapshot();
    expect(s.log, isEmpty);
    expect(calls, ['refresh']);
  });

  test(
    'A-I3: a rejected payment row carries student, month and amount',
    () async {
      await db.insert('students', {
        'id': 's1',
        'data': '{"name":"منى أحمد"}',
        'pending': 0,
      });
      await db.insert(LocalTables.commandLog, {
        'command_id': 'p1',
        'type': 'payment.record',
        'payload':
            '{"studentId":"s1","month":"2026-12","amount":"250.00","method":"cash"}',
        'status': 'rejected',
        'code': 'validation_failed',
        'at': 5,
        'acknowledged': 0,
      });
      final s = await controls.snapshot();
      expect(s.log.single.detail, 'منى أحمد - ديسمبر 2026 - 250 ج.م');
    },
  );

  test('the snapshot carries the last pull time', () async {
    final at = DateTime(2026, 12, 2, 10);
    await db.insert(LocalTables.syncState, {
      'key': SyncStateKeys.lastPullAt,
      'value': '${at.millisecondsSinceEpoch}',
    });
    expect((await controls.snapshot()).lastPullAt, at);
  });
}
