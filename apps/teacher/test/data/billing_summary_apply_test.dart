import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/db_opener.dart';
import 'package:mudarris_teacher/data/db/schema.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/billing_repository.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/ffi_db_opener.dart';
import 'sync/harness.dart';

const _tenant = '0193a1b2-0000-7000-8000-000000000001';

class _ScriptedApi extends SyncApi {
  _ScriptedApi()
    : super(
        ApiClient(
          baseUrl: Uri.parse('http://scripted.test'),
          http: FakeApi().client,
        ),
      );

  final script = <ChangesPage>[];

  @override
  Future<ChangesPage> changes({required int after, int limit = 500}) async =>
      script.removeAt(0);
}

ChangesPage _page(List<Map<String, Object?>> changes, int next) =>
    ChangesPage.fromJson({
      'changes': changes,
      'next': next,
      'hasMore': false,
      'permsKey': 'p1',
    });

Map<String, Object?> _summary(int seq, String status, {int? maxStudents}) => {
  'seq': seq,
  'entity': 'tenant_billing_summary',
  'id': _tenant,
  'op': 'upsert',
  'data': {
    'id': _tenant,
    'planCode': 'basic',
    'planName': 'أساسي',
    'status': status,
    'trialEndsAt': null,
    'currentPeriodEnd': '2026-12-10T21:00:00.000Z',
    'cancelAtPeriodEnd': false,
    'pastDueSince': null,
    'maxStudents': maxStudents,
    'maxAssistants': 1,
  },
};

void main() {
  group('feed apply', () {
    late Harness h;
    late _ScriptedApi api;
    late FeedApplier applier;

    setUp(() async {
      h = await Harness.create();
      api = _ScriptedApi();
      applier = FeedApplier(db: h.db, api: api, outbox: h.outbox);
    });
    tearDown(() => h.db.close());

    test(
      'a summary row upserts, replaces on change and reads back typed',
      () async {
        final repo = BillingSummaryRepository(db: h.db);
        // Whether anybody can pay is the server's word, kept as it was said last.
        expect(await repo.paymentsOpen(), isNull);
        for (final open in [false, true]) {
          await repo.keepPaymentsOpen(open);
          expect(await repo.paymentsOpen(), open);
        }
        expect(await repo.read(), isNull);

        api.script.add(_page([_summary(1, 'trial', maxStudents: 120)], 1));
        await applier.pullAll();
        var s = (await repo.read())!;
        expect(s.status, SubStatus.trial);
        expect(s.planName, 'أساسي');
        expect(s.maxStudents, 120);
        expect(s.id, _tenant);

        api.script.add(_page([_summary(2, 'past_due', maxStudents: 400)], 2));
        await applier.pullAll();
        s = (await repo.read())!;
        expect(s.status, SubStatus.pastDue);
        expect(s.maxStudents, 400);
        expect(
          await h.db.query('tenant_billing_summary'),
          hasLength(1),
          reason: 'one row per tenant',
        );
      },
    );

    test('a feed reset wipes and refills the summary', () async {
      api.script.add(_page([_summary(1, 'active')], 1));
      await applier.pullAll();
      api.script.add(_page([_summary(5, 'suspended')], 5));
      await applier.resetAndPull();
      final s = (await BillingSummaryRepository(db: h.db).read())!;
      expect(s.status, SubStatus.suspended);
    });

    test('watch emits the cached row after a pull', () async {
      final repo = BillingSummaryRepository(db: h.db);
      final seen = <SubStatus?>[];
      final sub = repo.watch().listen((s) => seen.add(s?.status));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(seen, [null]);
      sub.cancel();
    });
  });

  group('schemaVersion 1 and 2 -> 3', () {
    late Directory tmp;
    setUp(() async {
      sqfliteFfiInit();
      tmp = await Directory.systemTemp.createTemp('mudarris_mig_');
    });
    tearDown(() => tmp.delete(recursive: true));

    /// A tenant file exactly as the v1 build wrote it (no billing table), or as v2 did (no classes and expenses).
    Future<void> writeOld([int version = 1]) async {
      final later = [
        if (version < 2) 'tenant_billing_summary',
        'class_days',
        'expenses',
      ];
      final db = await databaseFactoryFfi.openDatabase(
        tenantDbPath(tmp.path, 't1'),
        options: OpenDatabaseOptions(
          version: version,
          onCreate: (db, _) async {
            for (final sql in schemaStatements()) {
              if (later.any(sql.contains)) continue;
              // v3 gave an adjustment the title of an extra.
              if (sql.contains('idx_invoice_adjustments_title')) continue;
              var old = sql.contains('CREATE TABLE invoice_adjustments')
                  ? sql.replaceFirst(', title TEXT', '')
                  : sql;
              // v1 had no `details` column on command_log.
              if (version < 2) old = old.replaceFirst('details TEXT, ', '');
              await db.execute(old);
            }
          },
        ),
      );
      await db.insert('students', {
        'id': 's1',
        'data': '{"name":"سلمى"}',
        'name': 'سلمى',
      });
      await db.insert('outbox', {
        'command_id': 'c1',
        'type': 'student.create',
        'payload': '{}',
        'created_at': 1,
      });
      await db.close();
    }

    test(
      'adds the tables, keeps every row and the outbox, flags a reset',
      () async {
        await writeOld();
        final db = await FfiDbOpener(directory: tmp.path).open('t1');
        addTearDown(db.close);
        expect(await db.getVersion(), 3);
        expect(await db.query('students'), hasLength(1));
        expect(await db.query('outbox'), hasLength(1));
        final cols = [
          for (final r in await db.rawQuery(
            'PRAGMA table_info(tenant_billing_summary)',
          ))
            r['name']! as String,
        ];
        expect(cols, ['id', 'data', 'pending', 'pending_command_id']);
        final logCols = [
          for (final r in await db.rawQuery('PRAGMA table_info(command_log)'))
            r['name']! as String,
        ];
        expect(
          logCols,
          contains('details'),
          reason: 'rejection details column',
        );
        final flag = await db.query(
          LocalTables.syncState,
          where: 'key = ?',
          whereArgs: [SyncStateKeys.needsReset],
        );
        expect(flag.single['value'], '1');
      },
    );

    test('from 2: classes and expenses, the rest as it was', () async {
      await writeOld(2);
      final db = await FfiDbOpener(directory: tmp.path).open('t1');
      addTearDown(db.close);
      expect(await db.query('students'), hasLength(1));
      expect(await db.query('class_days'), isEmpty);
      expect(await db.query('expenses'), isEmpty);
      final flag = await db.query(
        LocalTables.syncState,
        where: 'key = ?',
        whereArgs: [SyncStateKeys.needsReset],
      );
      expect(flag.single['value'], '1');
    });

    test('a summary written after the upgrade survives a reopen', () async {
      await writeOld();
      final opener = FfiDbOpener(directory: tmp.path);
      var db = await opener.open('t1');
      final spec = feedTableFor('tenant_billing_summary')!;
      await db.insert(
        spec.table,
        spec.toRow(_tenant, (_summary(1, 'active')['data']! as Map).cast()),
      );
      await db.close();
      db = await opener.open('t1');
      addTearDown(db.close);
      expect(await db.getVersion(), 3);
      final s = (await BillingSummaryRepository(db: db).read())!;
      expect(s.status, SubStatus.active);
    });
  });
}
