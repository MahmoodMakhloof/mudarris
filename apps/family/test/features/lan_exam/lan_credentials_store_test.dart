import 'package:flutter_test/flutter_test.dart';

import 'lan_harness.dart';

void main() {
  late LanHarness h;
  setUp(() async {
    h = LanHarness();
    await h.setUp();
  });
  tearDown(() => h.tearDown());

  test('refresh keeps the body in the encrypted DB table only', () async {
    final rows = await h.db.query('lan_credentials');
    expect(rows, hasLength(1));
    expect(rows.single['entry_id'], h.entry.entryId);
    final ticket = (await h.store.ticket(h.entry.entryId, 1))!;
    expect(ticket, hasLength(64));
    expect(rows.single['body'], contains(ticket));
    // Not in prefs, other tables, or secure storage.
    for (final t in ['prefs', 'keys', 'http_cache']) {
      expect((await h.db.query(t)).toString(), isNot(contains(ticket)));
    }
    expect(h.kv.map.values.join(), isNot(contains(ticket)));
    expect(await h.store.challengeCount(h.entry.entryId), 10);
  });

  test('takeChallenge removes what it returns: each is used once', () async {
    final seen = <String>{};
    for (var i = 0; i < 10; i++) {
      final c = await h.store.takeChallenge(h.entry.entryId, 1);
      expect(c, isNotNull);
      expect(seen.add(c!.nonce), isTrue);
    }
    expect(await h.store.takeChallenge(h.entry.entryId, 1), isNull);
    expect(await h.store.takeChallenge(h.entry.entryId, 2), isNull);
  });

  test('concurrent takes never hand out one challenge twice', () async {
    final got = await Future.wait([
      for (var i = 0; i < 10; i++) h.store.takeChallenge(h.entry.entryId, 1),
    ]);
    expect(got.map((c) => c!.nonce).toSet(), hasLength(10));
  });

  test('refreshIfLow fetches only below 5 unused challenges', () async {
    int fetches() =>
        h.fake.requests.where((r) => r.path.contains('exam-lan')).length;
    final base = fetches();
    for (var i = 0; i < 5; i++) {
      await h.store.takeChallenge(h.entry.entryId, 1);
    }
    expect(await h.store.refreshIfLow(h.entry.entryId), isFalse); // 5 left
    expect(fetches(), base);
    await h.store.takeChallenge(h.entry.entryId, 1);
    expect(await h.store.refreshIfLow(h.entry.entryId), isTrue); // 4 left
    expect(fetches(), base + 1);
    expect(await h.store.challengeCount(h.entry.entryId), 10);
  });

  test('a failed refresh keeps what is stored', () async {
    h.fake.revokeDevice((await h.keyring.token(h.entry.entryId))!);
    await expectLater(h.store.refresh(h.entry.entryId), throwsA(anything));
    expect(await h.store.challengeCount(h.entry.entryId), 10);
    expect(await h.store.refreshIfLow(h.entry.entryId), isFalse);
  });

  test(
    'refreshAll refetches every key and swallows errors (offline)',
    () async {
      await h.db.delete('lan_credentials');
      await h.store.refreshAll();
      expect(await h.store.challengeCount(h.entry.entryId), 10);
      h.fake.revokeDevice((await h.keyring.token(h.entry.entryId))!);
      await h.db.delete('lan_credentials');
      await h.store.refreshAll(); // must not throw
      expect(await h.store.challengeCount(h.entry.entryId), 0);
    },
  );

  test('a challenge never prints its nonce', () async {
    final c = (await h.store.takeChallenge(h.entry.entryId, 1))!;
    expect(c.toString(), isNot(contains(c.nonce)));
    expect(c.toString(), isNot(contains(c.proof)));
  });
}
