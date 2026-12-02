import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/data/app_lifecycle_refresher.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/etag_cache.dart';
import 'package:mudarris_family/data/family_read_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../support/ffi_db_opener.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late FakeSecureKv kv;
  late KeyringStore keyring;
  late FakeFamilyApi fake;
  late FamilyApi api;
  late FamilyReadRepository repo;
  late DateTime now;
  final dropped = <KeyDropped>[];

  setUp(() async {
    db = await FfiDbOpener().open();
    kv = FakeSecureKv();
    keyring = KeyringStore(db, kv);
    fake = FakeFamilyApi();
    api = FamilyApi(
      ApiClient(baseUrl: fake.baseUrl, http: fake.client),
      isRelease: false,
    );
    now = DateTime.utc(2026, 12, 3, 10);
    repo = FamilyReadRepository(
      api: api,
      keyring: keyring,
      cache: EtagCache(db),
      clock: () => now,
    );
    dropped.clear();
    repo.dropped.listen(dropped.add);
  });
  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  Future<(String code, KeyEntry entry)> addKey(
    FamilyScope scope,
    String name, {
    Map<String, Object?>? bodies,
  }) async {
    final code = fake.issueCode(
      scope,
      studentName: name,
      tenantName: 'T-$name',
      bodies:
          bodies ??
          {
            '/family/home': {'who': name, 'v': 1},
          },
    );
    final r = await api.redeem(code);
    return (code, await keyring.add(r, code));
  }

  Future<Map<String, Object?>?> row(String entryId, String path) async {
    final rows = await db.query(
      'http_cache',
      where: 'entry_id = ? AND path = ?',
      whereArgs: [entryId, path],
    );
    return rows.isEmpty ? null : rows.single;
  }

  Map<String, dynamic> homeOf(Cached<Map<String, dynamic>> c) => c.data!;

  test(
    'Review Focus 1: rotating A drops only A; B and C keep reading',
    () async {
      final (codeA, a) = await addKey(FamilyScope.parent, 'A');
      final (_, b) = await addKey(FamilyScope.parent, 'B');
      final (_, c) = await addKey(FamilyScope.student, 'C');
      for (final e in [a, b, c]) {
        await repo.refresh(e.entryId, '/family/home');
      }
      expect(await row(a.entryId, '/family/home'), isNotNull);

      fake.rotate(codeA);
      final before = fake.requests.length;
      now = now.add(const Duration(seconds: 30));
      for (final e in [a, b, c]) {
        await repo.refresh(e.entryId, '/family/home');
      }
      expect(dropped.map((d) => d.entryId), [a.entryId]);
      expect(dropped.single.studentName, 'A');
      expect(dropped.single.tenantName, 'T-A');
      expect(await keyring.byId(a.entryId), isNull);
      expect(await keyring.token(a.entryId), isNull);
      expect(await row(a.entryId, '/family/home'), isNull);
      // No network call for the cleanup: 3 GETs only, no DELETE push-token.
      final sent = fake.requests.skip(before).toList();
      expect(sent, hasLength(3));
      expect(sent.any((r) => r.method == 'DELETE'), isFalse);
      // B and C still return data and keep their rows.
      for (final e in [b, c]) {
        expect(await keyring.byId(e.entryId), isNotNull);
        final first = await repo
            .watch(e.entryId, '/family/home', (j) => j)
            .first;
        expect(
          homeOf(first)['who'],
          e.studentName.isEmpty ? '' : e.studentName,
        );
      }
    },
  );

  test('I1: a stale 401 never deletes a key re-redeemed mid-flight', () async {
    final started = Completer<void>();
    final gate = Completer<void>();
    var gated = false;
    final gatedApi = FamilyApi(
      ApiClient(
        baseUrl: fake.baseUrl,
        http: MockClient((req) async {
          if (req.method == 'GET' && gated) {
            gated = false;
            started.complete();
            await gate.future;
          }
          final copy = http.Request(req.method, req.url)
            ..headers.addAll(req.headers)
            ..bodyBytes = req.bodyBytes;
          return http.Response.fromStream(await fake.client.send(copy));
        }),
      ),
      isRelease: false,
    );
    final gatedRepo = FamilyReadRepository(
      api: gatedApi,
      keyring: keyring,
      cache: EtagCache(db),
      clock: () => now,
    );
    addTearDown(gatedRepo.dispose);
    final dropsSeen = <KeyDropped>[];
    gatedRepo.dropped.listen(dropsSeen.add);

    final code = fake.issueCode(FamilyScope.parent, studentName: 'A');
    final first = await api.redeem(code);
    final entry = await keyring.add(first, code);
    gated = true;
    final inFlight = gatedRepo.refresh(entry.entryId, '/family/home');
    await started.future;
    // The user scans the replacement card meanwhile: same entry, new token.
    final second = await api.redeem(code);
    await keyring.add(second, code);
    fake.revokeDevice(first.deviceToken);
    gate.complete();
    await inFlight;

    expect(dropsSeen, isEmpty);
    expect(await keyring.byId(entry.entryId), isNotNull);
    expect(await keyring.token(entry.entryId), second.deviceToken);
  });

  test('I2: a failed drop is retried by the next 401', () async {
    final (codeA, a) = await addKey(FamilyScope.parent, 'A');
    fake.rotate(codeA);
    kv.deleteErrorOnce = StateError('secure storage down');
    await repo.refresh(a.entryId, '/family/home');
    expect(dropped, isEmpty);
    expect(await keyring.byId(a.entryId), isNotNull);
    await repo.refresh(a.entryId, '/family/home', force: true);
    expect(dropped.map((d) => d.entryId), [a.entryId]);
    expect(await keyring.byId(a.entryId), isNull);
  });

  test('M1: a failed refresh does not arm the 10 s skip', () async {
    final (_, a) = await addKey(FamilyScope.parent, 'A');
    fake.force('/family/home', 500);
    await repo.refresh(a.entryId, '/family/home');
    fake.clearForce();
    final n = fake.requests.length;
    await repo.refresh(a.entryId, '/family/home');
    expect(fake.requests.length - n, 1);
    expect(await row(a.entryId, '/family/home'), isNotNull);
  });

  test('M6: dispose closes watch streams', () async {
    final (_, a) = await addKey(FamilyScope.parent, 'A');
    final done = Completer<void>();
    repo
        .watch(a.entryId, '/family/home', (j) => j)
        .listen((_) {}, onDone: done.complete);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await repo.dispose();
    await done.future.timeout(const Duration(seconds: 2));
  });

  test(
    'a 429 keeps the cached body, sets error, keeps the key and ETag',
    () async {
      final (_, c) = await addKey(FamilyScope.parent, 'C');
      await repo.refresh(c.entryId, '/family/home');
      final etag = (await row(c.entryId, '/family/home'))!['etag'];
      fake.force('/family/home', 429);
      now = now.add(const Duration(seconds: 20));
      await repo.refresh(c.entryId, '/family/home');
      expect(await keyring.byId(c.entryId), isNotNull);
      expect((await row(c.entryId, '/family/home'))!['etag'], etag);
      final got = await repo
          .watch(c.entryId, '/family/home', (j) => j)
          .firstWhere((x) => !x.refreshing && x.error != null);
      expect(got.error!.kind, FamilyReadErrorKind.rateLimited);
      expect(homeOf(got)['who'], 'C');
      expect(dropped, isEmpty);
    },
  );

  test(
    'If-None-Match is the stored quoted ETag byte for byte; 304 keeps it',
    () async {
      final (_, a) = await addKey(FamilyScope.parent, 'A');
      await repo.refresh(a.entryId, '/family/home');
      final stored = (await row(a.entryId, '/family/home'))!;
      final etag = stored['etag']! as String;
      expect(etag.startsWith('"f1.') && etag.endsWith('"'), isTrue);
      expect(fake.requests.last.ifNoneMatch, isNull);

      now = now.add(const Duration(minutes: 1));
      await repo.refresh(a.entryId, '/family/home');
      expect(fake.requests.last.ifNoneMatch, etag);
      final after = (await row(a.entryId, '/family/home'))!;
      expect(after['etag'], etag);
      expect(after['body'], stored['body']);
      expect(after['fetched_at'], now.millisecondsSinceEpoch);
    },
  );

  test('a changed body replaces body and ETag together', () async {
    final (code, a) = await addKey(FamilyScope.parent, 'A');
    await repo.refresh(a.entryId, '/family/home');
    final old = (await row(a.entryId, '/family/home'))!['etag'];
    fake.setBody('/family/home', FamilyScope.parent, {
      'who': 'A',
      'v': 2,
    }, code: code);
    now = now.add(const Duration(minutes: 1));
    await repo.refresh(a.entryId, '/family/home');
    final r = (await row(a.entryId, '/family/home'))!;
    expect(r['etag'], isNot(old));
    expect(r['body'], contains('"v":2'));
  });

  test('an error response never stores an ETag or a row', () async {
    final (_, a) = await addKey(FamilyScope.parent, 'A');
    fake.force('/family/home', 500);
    await repo.refresh(a.entryId, '/family/home');
    expect(await row(a.entryId, '/family/home'), isNull);
    final c = await repo
        .watch(a.entryId, '/family/home', (j) => j)
        .firstWhere((x) => !x.refreshing && x.error != null);
    expect(c.data, isNull);
    expect(c.error!.kind, FamilyReadErrorKind.server);
  });

  test(
    'two refreshes within 10 s make one request; force and time bypass',
    () async {
      final (_, a) = await addKey(FamilyScope.parent, 'A');
      final n = fake.requests.length;
      await repo.refresh(a.entryId, '/family/home');
      await repo.refresh(a.entryId, '/family/home');
      expect(fake.requests.length - n, 1);
      // P4-9: exactly one forced request goes through.
      await repo.refresh(a.entryId, '/family/home', force: true);
      expect(fake.requests.length - n, 2);
      now = now.add(const Duration(seconds: 11));
      await repo.refresh(a.entryId, '/family/home');
      expect(fake.requests.length - n, 3);
    },
  );

  test('concurrent refreshes of one (entry, path) coalesce', () async {
    final (_, a) = await addKey(FamilyScope.parent, 'A');
    final n = fake.requests.length;
    await Future.wait([
      repo.refresh(a.entryId, '/family/home', force: true),
      repo.refresh(a.entryId, '/family/home', force: true),
      repo.refresh(a.entryId, '/family/home', force: true),
    ]);
    expect(fake.requests.length - n, 1);
  });

  test('queries are separate cache entries', () async {
    final (_, a) = await addKey(
      FamilyScope.parent,
      'A',
      bodies: {
        '/family/attendance?month=2026-11': {'m': 11},
        '/family/attendance?month=2026-12': {'m': 12},
      },
    );
    await repo.refresh(
      a.entryId,
      '/family/attendance',
      query: {'month': '2026-11'},
    );
    await repo.refresh(
      a.entryId,
      '/family/attendance',
      query: {'month': '2026-12'},
    );
    expect(
      (await row(a.entryId, '/family/attendance?month=2026-11'))!['body'],
      '{"m":11}',
    );
    expect(
      (await row(a.entryId, '/family/attendance?month=2026-12'))!['body'],
      '{"m":12}',
    );
  });

  test(
    'a missing token is a dropped key: cleanup, event, no request',
    () async {
      final (_, a) = await addKey(FamilyScope.parent, 'A');
      kv.map.remove(KeyringStore.tokenKey(a.entryId));
      final n = fake.requests.length;
      await repo.refresh(a.entryId, '/family/home');
      expect(fake.requests.length, n);
      expect(dropped.single.entryId, a.entryId);
      expect(await keyring.byId(a.entryId), isNull);
    },
  );

  test('a student key never requests money', () async {
    final (_, s) = await addKey(FamilyScope.student, 'S');
    final n = fake.requests.length;
    await repo.refresh(s.entryId, '/family/money');
    expect(fake.requests.length, n);
    expect(fake.requests.any((r) => r.path == '/family/money'), isFalse);
  });

  test('watch emits the cache first, then the fresh value', () async {
    final (code, a) = await addKey(FamilyScope.parent, 'A');
    await repo.refresh(a.entryId, '/family/home');
    fake.setBody('/family/home', FamilyScope.parent, {
      'who': 'A',
      'v': 2,
    }, code: code);
    now = now.add(const Duration(minutes: 1));
    final events = await repo
        .watch(a.entryId, '/family/home', (j) => j)
        .takeWhile((_) => true)
        .timeout(const Duration(seconds: 2), onTimeout: (s) => s.close())
        .toList();
    expect(events.first.data!['v'], 1);
    expect(events.last.data!['v'], 2);
    expect(events.last.refreshing, isFalse);
    expect(events.last.fetchedAt, now);
  });

  test(
    'resume refreshes the selected group visible routes, coalesced',
    () async {
      final (_, a) = await addKey(FamilyScope.parent, 'A');
      final (_, b) = await addKey(FamilyScope.parent, 'B');
      final groupId = 'g1';
      await db.insert('child_groups', {
        'group_id': groupId,
        'display_name': 'A',
      });
      await db.update(
        'keys',
        {'group_id': groupId},
        where: 'entry_id = ?',
        whereArgs: [a.entryId],
      );
      final visible = VisibleRoutes()
        ..groupId = groupId
        ..show('/family/home');
      final refresher = AppLifecycleRefresher(repo, keyring, visible)..attach();
      addTearDown(refresher.detach);
      {
        final n = fake.requests.length;
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        final sent = fake.requests.skip(n).toList();
        expect(
          sent,
          hasLength(1),
        ); // second resume inside 10 s; B not in the group
        expect(sent.single.path, '/family/home');
        expect(sent.single.authToken, await keyring.token(a.entryId));
        expect(b.entryId, isNot(a.entryId));
      }
    },
  );
}
