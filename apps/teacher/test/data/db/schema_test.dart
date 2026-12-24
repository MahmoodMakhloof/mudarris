import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart' show kFeedEntities;
import 'package:mudarris_teacher/data/db/schema.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/ffi_db_opener.dart';

/// The brief's table, written out literally so the registry cannot drift from it.
const _feedIndexColumns = <String, List<String>>{
  'students': [
    'group_id',
    'name',
    'card_code',
    'status',
    'deleted_at',
    'family_id',
  ],
  'groups': ['status', 'sort_order'],
  'lessons': [],
  'question_bank': ['lesson_id', 'deleted_at'],
  'exams': ['group_id', 'status'],
  'exam_results': ['exam_id', 'student_id'],
  'teacher_profiles': [],
  'teacher_links': ['platform'],
  'attendance': ['student_id', 'group_id', 'date'],
  'homework': ['student_id', 'group_id', 'date'],
  'pending_registrations': ['submitted_at'],
  'invoices': ['student_id', 'month', 'status'],
  'invoice_adjustments': ['invoice_id', 'status', 'title'],
  'billing_calendar': ['month'],
  'payment_events': ['invoice_id', 'student_id', 'kind', 'effective_ts'],
  'student_credits': [],
  'money_conflicts': ['student_id', 'status'],
  // Schema v2.
  'tenant_billing_summary': [],
  // Schema v3.
  'class_days': ['group_id', 'date', 'plan', 'new_date'],
  'expenses': ['date'],
};

const _localTables = <String, List<String>>{
  'outbox': [
    'seq',
    'command_id',
    'type',
    'payload',
    'client_ts',
    'created_at',
    'sent_at',
    'attempts',
    'quarantined',
    // Task 14 MUST (a): unrecognised result status is kept, then quarantined.
    'raw_status',
    'last_error',
    'last_attempt_at',
  ],
  'command_log': [
    'command_id',
    'type',
    'payload',
    'status',
    'code',
    'message',
    'details',
    'at',
    'acknowledged',
  ],
  // P3-8 (b): acked commands and the batch seq that fences their projections.
  'acked_commands': ['command_id', 'type', 'ack_seq', 'acked_at'],
  'sync_state': ['key', 'value'],
  'exam_files': ['hash', 'exam_id', 'set_name', 'body', 'fetched_at'],
  'exam_images': ['exam_id', 'image_id', 'bytes'],
  'lan_exam_state': ['exam_id', 'data'],
  'answer_photos': [
    'photo_id',
    'exam_id',
    'student_id',
    'bytes',
    'content_type',
    'uploaded',
  ],
  'whatsapp_templates': ['id', 'data'],
  'local_prefs': ['key', 'value'],
};

Future<List<String>> _columns(Database db, String table) async => [
  for (final r in await db.rawQuery('PRAGMA table_info($table)'))
    r['name']! as String,
];

void main() {
  late Database db;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
  });

  tearDown(() => db.close());

  test('schemaVersion is 3 and is the file user_version', () async {
    expect(schemaVersion, 3);
    expect(await db.getVersion(), 3);
  });

  test('creates exactly the feed tables and the local-only tables', () async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' AND name != 'android_metadata'",
    );
    final names = {for (final r in rows) r['name']! as String};
    expect(names, {..._feedIndexColumns.keys, ..._localTables.keys});
  });

  test('every feed table has id, data, pending, its index columns', () async {
    for (final e in _feedIndexColumns.entries) {
      final cols = await _columns(db, e.key);
      expect(cols, [
        'id',
        'data',
        'pending',
        'pending_command_id',
        ...e.value,
      ], reason: e.key);
      final info = await db.rawQuery('PRAGMA table_info(${e.key})');
      final byName = {for (final r in info) r['name']! as String: r};
      expect(byName['id']!['pk'], 1, reason: e.key);
      expect(byName['data']!['notnull'], 1, reason: e.key);
      expect(byName['pending']!['notnull'], 1, reason: e.key);
      expect(byName['pending']!['dflt_value'], '0', reason: e.key);
    }
  });

  test('every index column has its own index', () async {
    final rows = await db.rawQuery(
      "SELECT name, tbl_name FROM sqlite_master WHERE type = 'index' "
      "AND name NOT LIKE 'sqlite_%'",
    );
    final got = {for (final r in rows) r['name']! as String};
    final want = {
      for (final e in _feedIndexColumns.entries)
        for (final c in e.value) 'idx_${e.key}_$c',
      for (final t in _feedIndexColumns.keys) 'idx_${t}_pending_cmd',
      'idx_acked_commands_ack_seq',
    };
    expect(got, want);
    // The index really covers its column.
    final info = await db.rawQuery("PRAGMA index_info('idx_invoices_month')");
    expect(info.single['name'], 'month');
    // pending_cmd is partial: only rows projected by a local command.
    final sql =
        (await db.rawQuery(
              "SELECT sql FROM sqlite_master WHERE name = 'idx_students_pending_cmd'",
            )).single['sql']!
            as String;
    expect(sql, contains('(pending_command_id)'));
    expect(sql, contains('WHERE pending_command_id IS NOT NULL'));
  });

  test('local-only tables have the listed columns', () async {
    for (final e in _localTables.entries) {
      expect(await _columns(db, e.key), e.value, reason: e.key);
    }
  });

  test('outbox keeps order, unique command ids and its defaults', () async {
    await db.insert('outbox', {
      'command_id': 'c1',
      'type': 'student.create',
      'payload': '{}',
      'client_ts': '2026-12-01T09:30:00+02:00',
      'created_at': 1,
    });
    await db.insert('outbox', {
      'command_id': 'c2',
      'type': 'payment.record',
      'payload': '{}',
      'client_ts': '2026-12-01T09:30:01+02:00',
      'created_at': 2,
    });
    final rows = await db.query('outbox', orderBy: 'seq');
    expect([for (final r in rows) r['command_id']], ['c1', 'c2']);
    expect(rows.first['attempts'], 0);
    expect(rows.first['quarantined'], 0);
    expect(rows.first['sent_at'], isNull);
    expect(rows.first['raw_status'], isNull);
    await expectLater(
      db.insert('outbox', {
        'command_id': 'c1',
        'type': 'x',
        'payload': '{}',
        'created_at': 3,
      }),
      throwsA(
        isA<DatabaseException>().having(
          (e) => e.isUniqueConstraintError(),
          'unique',
          isTrue,
        ),
      ),
    );
    for (final missing in ['type', 'payload', 'created_at']) {
      final row = <String, Object?>{
        'command_id': 'n-$missing',
        'type': 'x',
        'payload': '{}',
        'created_at': 4,
      }..remove(missing);
      await expectLater(
        db.insert('outbox', row),
        throwsA(
          isA<DatabaseException>().having(
            (e) => e.isNotNullConstraintError(),
            'not null',
            isTrue,
          ),
        ),
        reason: missing,
      );
    }
  });

  test('a file from a newer schema is refused with a typed error', () async {
    final tmp = await Directory.systemTemp.createTemp('mudarris_dg_');
    addTearDown(() => tmp.delete(recursive: true));
    final o = FfiDbOpener(directory: tmp.path);
    final first = await o.open('t1');
    await first.setVersion(schemaVersion + 1);
    await first.close();
    await expectLater(
      o.open('t1'),
      throwsA(
        isA<SchemaDowngradeException>()
            .having((e) => e.fileVersion, 'fileVersion', schemaVersion + 1)
            .having((e) => e.appVersion, 'appVersion', schemaVersion),
      ),
    );
  });

  test('exam_images has a composite primary key', () async {
    await db.insert('exam_images', {'exam_id': 'e', 'image_id': 'i'});
    await db.insert('exam_images', {'exam_id': 'e', 'image_id': 'j'});
    await expectLater(
      db.insert('exam_images', {'exam_id': 'e', 'image_id': 'i'}),
      throwsA(isA<DatabaseException>()),
    );
  });

  group('kFeedTables registry (P3-17)', () {
    test('one spec per feed entity, the table named after the entity', () {
      expect({for (final s in kFeedTables) s.entity}, kFeedEntities);
      expect(kFeedTables.length, kFeedEntities.length);
      for (final s in kFeedTables) {
        expect(s.table, s.entity);
        expect([
          for (final c in s.indexColumns) c.column,
        ], _feedIndexColumns[s.entity]);
      }
      expect(feedTableFor('students')!.table, 'students');
      expect(feedTableFor('no_such_entity'), isNull);
    });

    test('kFeedTableNames is the wipe set: feed tables only', () {
      expect(kFeedTableNames.toSet(), _feedIndexColumns.keys.toSet());
      expect(kLocalTableNames.toSet(), _localTables.keys.toSet());
      expect(
        kFeedTableNames.toSet().intersection(kLocalTableNames.toSet()),
        isEmpty,
      );
    });

    test(
      'toRow stores the full data as JSON plus extracted index columns',
      () async {
        final spec = feedTableFor('students')!;
        final data = <String, dynamic>{
          'id': 's1',
          'name': 'منى',
          'cardCode': 'AB12CD',
          'groupId': 'g1',
          'status': 'active',
          'deletedAt': null,
          'familyId': 'f1',
          'privateSchedule': [
            {'day': 1},
          ],
          'isPrivate': false,
        };
        final row = spec.toRow('s1', data);
        expect(row['id'], 's1');
        expect(row['pending'], 0);
        expect(row['pending_command_id'], isNull);
        expect(row['group_id'], 'g1');
        expect(row['name'], 'منى');
        expect(row['card_code'], 'AB12CD');
        expect(row['status'], 'active');
        expect(row['deleted_at'], isNull);
        expect(row['family_id'], 'f1');
        await db.insert('students', row);
        final back = (await db.query('students')).single;
        expect(spec.decodeData(back), data);

        final groups = feedTableFor('groups')!.toRow(
          'g1',
          {'id': 'g1', 'status': 'active', 'sortOrder': 3},
          pending: true,
          pendingCommandId: 'c9',
        );
        expect(groups['sort_order'], 3);
        expect(groups['pending'], 1);
        expect(groups['pending_command_id'], 'c9');
      },
    );

    test('student_credits takes its id from studentId', () {
      final spec = feedTableFor('student_credits')!;
      expect(spec.idField, 'studentId');
      expect(spec.idOf({'studentId': 's7', 'balance': '0.00'}), 's7');
      expect(feedTableFor('teacher_profiles')!.idField, 'id');
    });
  });

  test('sync_state keys are the documented ones', () {
    expect(SyncStateKeys.all, {
      'cursor',
      'perms_key',
      'user_id',
      'tenant_id',
      'last_pull_at',
      'update_required',
      'needs_reset',
    });
  });
}
