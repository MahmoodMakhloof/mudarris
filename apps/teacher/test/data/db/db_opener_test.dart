import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/db/db_opener.dart';
import 'package:mudarris_teacher/data/db/schema.dart';
import 'package:mudarris_teacher/data/secure/secure_key_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/ffi_db_opener.dart';

/// What SQLCipher raises when the key is wrong or gone (SQLITE_NOTADB = 26).
class _NotADatabase extends DatabaseException {
  _NotADatabase() : super('file is not a database');
  @override
  int? getResultCode() => 26;
  @override
  Object? get result => null;
}

/// The shape sqflite_sqlcipher 3.4.1 really throws for a wrong key on device:
/// `DatabaseException('open_failed <path>')`, no result code, no "not a database"
/// text (Android `SqfliteSqlCipherPlugin.handleException`, iOS `.m`). Same message
/// as `SqfliteDatabaseException('open_failed /path', null)`, which is not exported.
class _OpenFailed extends DatabaseException {
  _OpenFailed(String path) : super('open_failed $path');
  @override
  int? getResultCode() => null;
  @override
  Object? get result => null;
}

class _OtherDbError extends DatabaseException {
  _OtherDbError() : super('disk I/O error');
  @override
  int? getResultCode() => 10;
  @override
  Object? get result => null;
}

/// Wraps a real opener; throws [error] on the first [failures] opens.
class _FlakyOpener implements DbOpener {
  _FlakyOpener(this.inner, {this.failures = 1, DatabaseException? error})
    : error = error ?? _NotADatabase();
  final DbOpener inner;
  final DatabaseException error;
  int failures;
  int opens = 0;
  final moved = <(String, int)>[];

  @override
  Future<Database> open(String tenantId) async {
    opens++;
    if (failures > 0) {
      failures--;
      throw error;
    }
    return inner.open(tenantId);
  }

  @override
  Future<String?> moveAside(String tenantId, int epochMs) async {
    moved.add((tenantId, epochMs));
    return inner.moveAside(tenantId, epochMs);
  }
}

class _FakeKeys implements SecureKeyStore {
  _FakeKeys({this.readError});
  final Object? readError;
  final names = <String>[];
  final Uint8List key = Uint8List.fromList(List.generate(32, (i) => i * 7));
  @override
  Future<Uint8List> getOrCreate(String name) async {
    names.add(name);
    final e = readError;
    if (e != null) throw e;
    return key;
  }
}

void main() {
  late Directory dir;
  final opened = <Database>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mudarris_db_');
  });

  tearDown(() async {
    for (final db in opened) {
      if (db.isOpen) await db.close();
    }
    opened.clear();
    dir.deleteSync(recursive: true);
  });

  Future<DbOpenResult> open(
    DbOpener o,
    String tenantId, {
    DateTime Function()? clock,
  }) async {
    final r = await openTenantDb(o, tenantId, clock: clock);
    opened.add(r.db);
    return r;
  }

  test('file name is mudarris_<tenantId>.db; bad tenant ids are refused', () {
    expect(tenantDbFileName('t1'), 'mudarris_t1.db');
    expect(
      tenantDbFileName('0193a1b2-0000-7000-8000-00000000abcd'),
      'mudarris_0193a1b2-0000-7000-8000-00000000abcd.db',
    );
    for (final bad in ['', '../x', 'a/b', r'a\b', 'a b', 'x.db']) {
      expect(() => tenantDbFileName(bad), throwsArgumentError, reason: bad);
    }
  });

  test('t1 and t2 open different files with the full schema', () async {
    final o = FfiDbOpener(directory: dir.path);
    final r1 = await open(o, 't1');
    final r2 = await open(o, 't2');
    expect(r1.db.path, '${dir.path}/mudarris_t1.db');
    expect(r2.db.path, '${dir.path}/mudarris_t2.db');
    expect(r1.recoveredFromUnreadable, isFalse);
    expect(r1.lostOutboxCount, isNull);
    expect(r1.movedAsidePath, isNull);

    await r1.db.insert('sync_state', {'key': 'tenant_id', 'value': 't1'});
    expect(await r2.db.query('sync_state'), isEmpty);
    expect(await r1.db.getVersion(), schemaVersion);
    expect(File('${dir.path}/mudarris_t1.db').existsSync(), isTrue);
    expect(File('${dir.path}/mudarris_t2.db').existsSync(), isTrue);
  });

  test('reopening the same tenant keeps its data', () async {
    final o = FfiDbOpener(directory: dir.path);
    final r1 = await open(o, 't1');
    await r1.db.insert('local_prefs', {'key': 'k', 'value': 'v'});
    await r1.db.close();
    final again = await open(o, 't1');
    expect(again.recoveredFromUnreadable, isFalse);
    expect((await again.db.query('local_prefs')).single['value'], 'v');
  });

  test(
    'file is not a database: renamed *.unreadable-<epoch>, fresh DB',
    () async {
      final inner = FfiDbOpener(directory: dir.path);
      // A previous DB exists on disk (its key is "gone").
      final old = await open(inner, 't1');
      await old.db.insert('outbox', {
        'command_id': 'c1',
        'type': 'payment.record',
        'payload': '{}',
        'created_at': 1,
      });
      await old.db.close();

      final flaky = _FlakyOpener(inner);
      final at = DateTime.fromMillisecondsSinceEpoch(1764667800000);
      final r = await open(flaky, 't1', clock: () => at);

      expect(r.recoveredFromUnreadable, isTrue);
      expect(
        r.movedAsidePath,
        '${dir.path}/mudarris_t1.db.unreadable-1764667800000',
      );
      // The outbox of an undecryptable file cannot be counted: "غير معروف".
      expect(r.lostOutboxCount, isNull);
      expect(flaky.moved, [('t1', 1764667800000)]);
      expect(flaky.opens, 2);
      final aside = File('${dir.path}/mudarris_t1.db.unreadable-1764667800000');
      expect(aside.existsSync(), isTrue);
      expect(await r.db.query('outbox'), isEmpty);
      expect(await r.db.getVersion(), schemaVersion);
      expect(r.db.path, '${dir.path}/mudarris_t1.db');
    },
  );

  test('a real non-database file on disk is recovered the same way', () async {
    final path = '${dir.path}/mudarris_t1.db';
    File(path).writeAsBytesSync(List.filled(4096, 0x5A));
    final r = await open(
      FfiDbOpener(directory: dir.path),
      't1',
      clock: () => DateTime.fromMillisecondsSinceEpoch(42),
    );
    expect(r.recoveredFromUnreadable, isTrue);
    expect(File('$path.unreadable-42').readAsBytesSync().first, 0x5A);
    expect(await r.db.query('outbox'), isEmpty);
  });

  test('does not loop: a second unreadable open is rethrown', () async {
    final flaky = _FlakyOpener(FfiDbOpener(directory: dir.path), failures: 5);
    await expectLater(
      openTenantDb(flaky, 't1'),
      throwsA(isA<DatabaseException>()),
    );
    expect(flaky.opens, 2);
    expect(flaky.moved, hasLength(1));
  });

  test('other database errors are rethrown, nothing is moved', () async {
    final flaky = _FlakyOpener(
      FfiDbOpener(directory: dir.path),
      error: _OtherDbError(),
    );
    await expectLater(
      openTenantDb(flaky, 't1'),
      throwsA(isA<DatabaseException>()),
    );
    expect(flaky.moved, isEmpty);
  });

  test('isUnreadableDbError matches SQLITE_NOTADB only', () {
    expect(isUnreadableDbError(_NotADatabase()), isTrue);
    expect(isUnreadableDbError(_OtherDbError()), isFalse);
    expect(isUnreadableDbError(_OpenFailed('/x')), isFalse);
    expect(
      isUnreadableDbError(UnreadableDatabaseException('/x', _OpenFailed('/x'))),
      isTrue,
    );
  });

  test('moveDbFilesAside also moves journal siblings', () async {
    final path = '${dir.path}/mudarris_t9.db';
    File(path).writeAsStringSync('db');
    File('$path-wal').writeAsStringSync('wal');
    File('$path-journal').writeAsStringSync('j');
    final moved = await moveDbFilesAside(path, 7);
    expect(moved, '$path.unreadable-7');
    expect(File(path).existsSync(), isFalse);
    expect(File('$path.unreadable-7').readAsStringSync(), 'db');
    expect(File('$path.unreadable-7-wal').readAsStringSync(), 'wal');
    expect(File('$path.unreadable-7-journal').readAsStringSync(), 'j');
    expect(await moveDbFilesAside('${dir.path}/missing.db', 7), isNull);
  });

  group('SqlCipherDbOpener', () {
    test(
      'password is hex of the db_key_<tenantId> key; path per tenant',
      () async {
        final keys = _FakeKeys();
        String? gotPath;
        String? gotPassword;
        int? gotVersion;
        final o = SqlCipherDbOpener(
          keys,
          directory: dir.path,
          openFn: (path, {required password, required version}) async {
            gotPath = path;
            gotPassword = password;
            gotVersion = version;
            final db = await FfiDbOpener().open('x');
            opened.add(db);
            return db;
          },
        );
        await o.open('t1');
        expect(keys.names, ['db_key_t1']);
        expect(gotPath, '${dir.path}/mudarris_t1.db');
        expect(gotVersion, schemaVersion);
        expect(gotPassword, hasLength(64));
        expect(gotPassword, matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(gotPassword!.substring(0, 6), '00070e');
      },
    );

    SqlCipherDbOpener throwingOpener(_FakeKeys keys, {required int fails}) {
      var left = fails;
      return SqlCipherDbOpener(
        keys,
        directory: dir.path,
        openFn: (path, {required password, required version}) async {
          if (left-- > 0) throw _OpenFailed(path);
          final db = await FfiDbOpener(directory: dir.path).open('t1');
          opened.add(db);
          return db;
        },
      );
    }

    test(
      'device shape: open_failed on an existing non-SQLite file recovers',
      () async {
        final path = '${dir.path}/mudarris_t1.db';
        // An encrypted SQLCipher file: no plaintext "SQLite format 3" header.
        File(
          path,
        ).writeAsBytesSync(List.generate(4096, (i) => (i * 31) & 0xff));
        final r = await open(
          throwingOpener(_FakeKeys(), fails: 1),
          't1',
          clock: () => DateTime.fromMillisecondsSinceEpoch(99),
        );
        expect(r.recoveredFromUnreadable, isTrue);
        expect(r.movedAsidePath, '$path.unreadable-99');
        expect(File('$path.unreadable-99').existsSync(), isTrue);
        expect(await r.db.query('outbox'), isEmpty);
      },
    );

    test(
      'open_failed with no file on disk is rethrown, nothing moved',
      () async {
        await expectLater(
          openTenantDb(throwingOpener(_FakeKeys(), fails: 1), 't1'),
          throwsA(isA<DatabaseException>()),
        );
        expect(dir.listSync(), isEmpty);
      },
    );

    test(
      'open_failed on an empty or plaintext SQLite file is rethrown',
      () async {
        final path = '${dir.path}/mudarris_t1.db';
        File(path).writeAsBytesSync([]);
        await expectLater(
          openTenantDb(throwingOpener(_FakeKeys(), fails: 1), 't1'),
          throwsA(isA<DatabaseException>()),
        );
        File(path).writeAsBytesSync([
          ...'SQLite format 3'.codeUnits,
          0,
          ...List.filled(100, 1),
        ]);
        await expectLater(
          openTenantDb(throwingOpener(_FakeKeys(), fails: 1), 't1'),
          throwsA(isA<DatabaseException>()),
        );
        expect(File(path).existsSync(), isTrue);
      },
    );

    test('a key read error propagates and never moves the DB aside', () async {
      final path = '${dir.path}/mudarris_t1.db';
      File(path).writeAsBytesSync(List.filled(4096, 0x33));
      final o = SqlCipherDbOpener(
        _FakeKeys(readError: StateError('keystore unavailable')),
        directory: dir.path,
        openFn: (path, {required password, required version}) =>
            throw StateError('must not open without a key'),
      );
      await expectLater(openTenantDb(o, 't1'), throwsA(isA<StateError>()));
      expect(File(path).existsSync(), isTrue);
      expect(dir.listSync(), hasLength(1));
    });

    test('moveAside renames the tenant file', () async {
      File('${dir.path}/mudarris_t1.db').writeAsStringSync('x');
      final o = SqlCipherDbOpener(_FakeKeys(), directory: dir.path);
      expect(
        await o.moveAside('t1', 5),
        '${dir.path}/mudarris_t1.db.unreadable-5',
      );
    });
  });
}
