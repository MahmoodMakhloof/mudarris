import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../support/ffi_db_opener.dart';

RedeemResult redeem({
  String tenant = 't1',
  String student = 's1',
  String name = 'عمر أحمد',
  String scope = 'parent',
  String token = 'tok-1',
}) => RedeemResult.fromJson({
  'scope': scope,
  'student': {'id': student, 'name': name},
  'tenant': {'id': tenant, 'displayName': 'أ. $tenant'},
  'deviceToken': token,
});

void main() {
  late Database db;
  late FakeSecureKv kv;
  late KeyringStore store;

  setUp(() async {
    db = await FfiDbOpener().open();
    kv = FakeSecureKv();
    store = KeyringStore(db, kv);
  });
  tearDown(() => db.close());

  test(
    'add stores the token only in secure storage under key_<entryId>',
    () async {
      final e = await store.add(redeem(), 'ABCD-EFGH-JKLM');
      expect(kv.map['key_${e.entryId}'], 'tok-1');
      expect(await store.token(e.entryId), 'tok-1');
      expect(e.scope, FamilyScope.parent);
      expect(e.tenantName, 'أ. t1');
      expect(e.groupId, isNull);
      expect(e.pushRegistered, isFalse);
      // Neither the token nor the code is in the DB or in toString.
      for (final t in ['keys', 'child_groups', 'http_cache', 'prefs']) {
        final dump = (await db.query(t)).toString();
        expect(dump, isNot(contains('tok-1')), reason: t);
        expect(dump, isNot(contains('ABCD')), reason: t);
      }
      expect(e.toString(), isNot(contains('tok-1')));
      expect(e.toString(), isNot(contains('ABCD')));
    },
  );

  test(
    're-scan upserts: same (tenant, student, scope) keeps entry_id and group_id',
    () async {
      final a = await store.add(redeem(), 'c1');
      await db.update(
        'keys',
        {'group_id': 'g1'},
        where: 'entry_id = ?',
        whereArgs: [a.entryId],
      );
      final b = await store.add(
        redeem(token: 'tok-2', name: 'عمر أحمد علي'),
        'c2',
      );
      expect(b.entryId, a.entryId);
      expect(b.groupId, 'g1');
      expect(b.studentName, 'عمر أحمد علي');
      expect(await store.token(a.entryId), 'tok-2');
      expect(await store.entries(), hasLength(1));
    },
  );

  test('different scope or tenant or student is a different entry', () async {
    final a = await store.add(redeem(), 'c');
    final s = await store.add(redeem(scope: 'student', token: 't2'), 'c');
    final t = await store.add(redeem(tenant: 't2', token: 't3'), 'c');
    final k = await store.add(redeem(student: 's2', token: 't4'), 'c');
    expect({a.entryId, s.entryId, t.entryId, k.entryId}, hasLength(4));
    expect(await store.token(s.entryId), 't2');
    expect((await store.byId(s.entryId))!.scope, FamilyScope.student);
    expect(await store.byId('missing'), isNull);
    expect(await store.token('missing'), isNull);
  });

  test(
    'remove deletes token, cache rows, credentials and the empty group',
    () async {
      final a = await store.add(redeem(), 'c');
      final b = await store.add(redeem(student: 's2', token: 'tb'), 'c');
      await db.insert('child_groups', {
        'group_id': 'g1',
        'display_name': 'x',
        'sort_order': 0,
      });
      await db.update('keys', {'group_id': 'g1'});
      for (final e in [a, b]) {
        await db.insert('http_cache', {
          'entry_id': e.entryId,
          'path': '/p',
          'body': '{}',
          'fetched_at': 1,
        });
        await db.insert('lan_credentials', {
          'entry_id': e.entryId,
          'body': '{}',
          'fetched_at': 1,
        });
      }
      await store.remove(a.entryId);
      expect(kv.map.containsKey('key_${a.entryId}'), isFalse);
      expect(kv.map.containsKey('key_${b.entryId}'), isTrue);
      expect((await db.query('http_cache')).single['entry_id'], b.entryId);
      expect((await db.query('lan_credentials')).single['entry_id'], b.entryId);
      expect(await db.query('child_groups'), hasLength(1)); // b still in it
      await store.remove(b.entryId);
      expect(await db.query('child_groups'), isEmpty);
      expect(await store.entries(), isEmpty);
      expect(await db.query('http_cache'), isEmpty);
    },
  );

  test('two concurrent adds for one identity make one entry', () async {
    final rs = await Future.wait([
      store.add(redeem(token: 'tok-a'), 'c'),
      store.add(redeem(token: 'tok-b'), 'c'),
    ]);
    expect(rs[0].entryId, rs[1].entryId);
    expect(await store.entries(), hasLength(1));
    expect(await store.token(rs[0].entryId), 'tok-b');
  });

  test('a failed insert rolls the token back', () async {
    await db.execute(
      "CREATE TRIGGER no_keys BEFORE INSERT ON keys "
      "BEGIN SELECT RAISE(ABORT, 'x'); END",
    );
    await expectLater(store.add(redeem(), 'c'), throwsA(anything));
    expect(kv.map, isEmpty);
    expect(await store.entries(), isEmpty);
  });

  test('remove retried after a failed transaction succeeds', () async {
    final a = await store.add(redeem(), 'c');
    await db.execute('ALTER TABLE lan_credentials RENAME TO lan_tmp');
    await expectLater(store.remove(a.entryId), throwsA(anything));
    // Token already deleted, entry still listed (Task 7 cleans it up).
    expect(await store.entries(), hasLength(1));
    expect(await store.token(a.entryId), isNull);
    await db.execute('ALTER TABLE lan_tmp RENAME TO lan_credentials');
    await store.remove(a.entryId);
    expect(await store.entries(), isEmpty);
    await store.remove(a.entryId); // idempotent
  });

  test('a secure-storage failure on remove leaves the DB untouched', () async {
    final a = await store.add(redeem(), 'c');
    final failing = KeyringStore(db, _ThrowingDelete(kv));
    await expectLater(failing.remove(a.entryId), throwsStateError);
    expect(await store.entries(), hasLength(1));
  });

  test(
    'secure-storage read error surfaces and never fabricates a token',
    () async {
      final a = await store.add(redeem(), 'c');
      kv.readError = StateError('keystore');
      await expectLater(store.token(a.entryId), throwsStateError);
    },
  );

  test('db key: created once; read error never makes a new key', () async {
    final keys = FlutterSecureKeyStore(kv);
    final k1 = await keys.getOrCreate('db_key_family');
    expect(k1, hasLength(32));
    expect(await keys.getOrCreate('db_key_family'), k1);
    final before = Map.of(kv.map);
    kv.readError = StateError('keystore');
    await expectLater(
      FlutterSecureKeyStore(kv).getOrCreate('db_key_family'),
      throwsStateError,
    );
    expect(kv.map, before);
    kv.readError = null;
    kv.map['db_key_family'] = 'not-a-key';
    await expectLater(
      keys.getOrCreate('db_key_family'),
      throwsA(isA<CorruptKeyException>()),
    );
  });

  group('db opener and recovery', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('fam_db_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('persists across reopen; schema has all tables', () async {
      final o = FfiDbOpener(directory: dir.path);
      final r = await openFamilyDb(o);
      expect(r.recoveredFromUnreadable, isFalse);
      final s = KeyringStore(r.db, kv);
      final e = await s.add(redeem(), 'c');
      await r.db.close();
      final r2 = await openFamilyDb(o);
      expect(
        (await KeyringStore(r2.db, kv).entries()).single.entryId,
        e.entryId,
      );
      final names = (await r2.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      )).map((m) => m['name']).toSet();
      expect(
        names,
        containsAll([
          'keys',
          'child_groups',
          'http_cache',
          'seen_push',
          'lan_credentials',
          'prefs',
        ]),
      );
      await r2.db.close();
    });

    test(
      'a non-database file is moved aside and a fresh DB flags the notice',
      () async {
        final path = '${dir.path}/$familyDbFileName';
        File(path).writeAsBytesSync(List.filled(4096, 0x5A));
        final r = await openFamilyDb(
          FfiDbOpener(directory: dir.path),
          clock: () => DateTime.fromMillisecondsSinceEpoch(42),
        );
        expect(r.recoveredFromUnreadable, isTrue);
        expect(File('$path.unreadable-42').existsSync(), isTrue);
        expect(await readRecoveryFlag(r.db), isTrue);
        await clearRecoveryFlag(r.db);
        expect(await readRecoveryFlag(r.db), isFalse);
        await r.db.close();
      },
    );

    test(
      'NOTADB and open_failed-on-encrypted-file are unreadable; other errors are not',
      () async {
        expect(
          isUnreadableDbError(const UnreadableDatabaseException('/x', 'c')),
          isTrue,
        );
        expect(isUnreadableDbError(StateError('x')), isFalse);
      },
    );

    test(
      'an opener error that is not unreadable is rethrown, nothing moved',
      () async {
        final o = _Failing(
          FfiDbOpener(directory: dir.path),
          StateError('disk'),
        );
        await expectLater(openFamilyDb(o), throwsStateError);
        expect(o.moved, 0);
      },
    );

    test('does not loop: second unreadable open is rethrown', () async {
      final o = _Failing(
        FfiDbOpener(directory: dir.path),
        const UnreadableDatabaseException('/x', 'c'),
        failures: 5,
      );
      await expectLater(
        openFamilyDb(o),
        throwsA(isA<UnreadableDatabaseException>()),
      );
      expect(o.opens, 2);
      expect(o.moved, 1);
    });
  });

  group('updateScope', () {
    Future<void> cacheRow(String entryId, String path) =>
        db.insert('http_cache', {
          'entry_id': entryId,
          'path': path,
          'etag': '"f1.x"',
          'body': '{"money":{}}',
          'fetched_at': 1,
        });

    test('a real scope change deletes that entry\'s cache rows only', () async {
      final a = await store.add(redeem(student: 's1'), 'AAAA-AAAA-AAAA');
      final b = await store.add(
        redeem(student: 's2', token: 'tok-2'),
        'BBBB-BBBB-BBBB',
      );
      await cacheRow(a.entryId, '/family/home');
      await cacheRow(a.entryId, '/family/money');
      await cacheRow(b.entryId, '/family/home');
      expect(await store.updateScope(a.entryId, FamilyScope.student), isTrue);
      expect(
        await db.query(
          'http_cache',
          where: 'entry_id = ?',
          whereArgs: [a.entryId],
        ),
        isEmpty,
      );
      expect(
        await db.query(
          'http_cache',
          where: 'entry_id = ?',
          whereArgs: [b.entryId],
        ),
        hasLength(1),
      );
      expect((await store.byId(a.entryId))!.scope, FamilyScope.student);
    });

    test('the same scope keeps the cache', () async {
      final a = await store.add(redeem(), 'AAAA-AAAA-AAAA');
      await cacheRow(a.entryId, '/family/home');
      expect(await store.updateScope(a.entryId, FamilyScope.parent), isFalse);
      expect(await db.query('http_cache'), hasLength(1));
    });

    test('a unique-index clash returns false and changes nothing', () async {
      final p = await store.add(redeem(scope: 'parent'), 'AAAA-AAAA-AAAA');
      final s = await store.add(
        redeem(scope: 'student', token: 'tok-2'),
        'BBBB-BBBB-BBBB',
      );
      await cacheRow(p.entryId, '/family/home');
      expect(await store.updateScope(p.entryId, FamilyScope.student), isFalse);
      expect((await store.byId(p.entryId))!.scope, FamilyScope.parent);
      expect(await db.query('http_cache'), hasLength(1));
      expect(s.scope, FamilyScope.student);
    });

    test('any other database error is rethrown', () async {
      final a = await store.add(redeem(), 'AAAA-AAAA-AAAA');
      await db.execute('DROP TABLE http_cache');
      await expectLater(
        store.updateScope(a.entryId, FamilyScope.student),
        throwsA(isA<DatabaseException>()),
      );
      // Rolled back: the scope did not change.
      expect((await store.byId(a.entryId))!.scope, FamilyScope.parent);
    });
  });
}

class _ThrowingDelete extends FakeSecureKv {
  _ThrowingDelete(FakeSecureKv inner) {
    map.addAll(inner.map);
  }
  @override
  Future<void> delete(String key) => throw StateError('delete failed');
}

class _Failing implements DbOpener {
  _Failing(this.inner, this.error, {this.failures = 1});
  final DbOpener inner;
  final Object error;
  int failures;
  int opens = 0;
  int moved = 0;
  @override
  Future<Database> open() async {
    opens++;
    if (failures > 0) {
      failures--;
      throw error;
    }
    return inner.open();
  }

  @override
  Future<String?> moveAside(int epochMs) async {
    moved++;
    return inner.moveAside(epochMs);
  }
}
