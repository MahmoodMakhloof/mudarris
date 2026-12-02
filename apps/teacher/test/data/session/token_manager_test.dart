import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/session/session_store.dart';
import 'package:mudarris_teacher/data/session/token_manager.dart';

import '../../support/memory_kv.dart';

void main() {
  group('TokenManager (unit)', () {
    late MemoryKv kv;
    late SessionStore store;

    setUp(() async {
      kv = MemoryKv();
      store = SessionStore(kv);
      await store.write('ref-0');
      kv.log.clear();
    });

    test('concurrent refreshAfter401 callers share one refresh', () async {
      var calls = 0;
      final gate = Completer<void>();
      final tm = TokenManager(
        store: store,
        refresh: (rt) async {
          calls++;
          await gate.future;
          return const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1');
        },
      );
      final a = tm.refreshAfter401();
      final b = tm.refreshAfter401();
      gate.complete();
      expect(await Future.wait([a, b]), ['acc-1', 'acc-1']);
      expect(calls, 1);
      expect(await tm.accessToken(), 'acc-1');
    });

    test('the rotated refresh token is persisted before the access token is '
        'returned', () async {
      final tm = TokenManager(
        store: store,
        refresh: (rt) async =>
            const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1'),
      );
      kv.writeGate = Completer<void>();
      var done = false;
      final f = tm.refreshAfter401().then((v) {
        done = true;
        kv.log.add('returned $v');
        return v;
      });
      await pumpEventQueue();
      expect(done, isFalse, reason: 'must wait for the secure-storage write');
      expect(await tm.accessToken(), isNull);
      kv.writeGate!.complete();
      expect(await f, 'acc-1');
      expect(kv.log, ['write session_refresh_token', 'returned acc-1']);
      expect(kv.values['session_refresh_token'], 'ref-1');
    });

    for (final code in ['token_reused', 'invalid_token']) {
      test(
        '$code on refresh emits SessionExpired and clears the tokens',
        () async {
          final tm = TokenManager(
            store: store,
            refresh: (rt) async =>
                throw ApiException(status: 401, code: code, message: 'x'),
          );
          final events = <AuthEvent>[];
          final sub = tm.events.listen(events.add);
          expect(await tm.refreshAfter401(), isNull);
          await pumpEventQueue();
          expect(events, hasLength(1));
          expect((events.single as SessionExpired).reason, code);
          expect(await tm.refreshToken(), isNull);
          await sub.cancel();
        },
      );
    }

    test(
      'a network failure on refresh keeps the session and emits nothing',
      () async {
        final tm = TokenManager(
          store: store,
          refresh: (rt) async => throw NetworkException('offline'),
        );
        final events = <AuthEvent>[];
        final sub = tm.events.listen(events.add);
        await expectLater(
          tm.refreshAfter401(),
          throwsA(isA<NetworkException>()),
        );
        await pumpEventQueue();
        expect(events, isEmpty);
        expect(await tm.refreshToken(), 'ref-0');
        await sub.cancel();
      },
    );

    test('ensureAccess refreshes only when no access token is held', () async {
      var calls = 0;
      final tm = TokenManager(
        store: store,
        refresh: (rt) async {
          calls++;
          return TokenPair(
            accessToken: 'acc-$calls',
            refreshToken: 'ref-$calls',
          );
        },
      );
      expect(await tm.ensureAccess(), 'acc-1');
      expect(await tm.ensureAccess(), 'acc-1');
      expect(calls, 1);
    });
  });

  group('StaffClients over FakeApi', () {
    late FakeApi fake;
    late StaffClients c;

    setUp(() async {
      fake = FakeApi();
      c = StaffClients.build(
        baseUrl: fake.baseUrl,
        http: fake.client,
        store: SessionStore(MemoryKv()),
      );
      final s = await c.auth.login(FakeApi.ownerEmail, FakeApi.ownerPassword);
      await c.tokens.setSession(s.tokens);
    });

    test('two concurrent 401s make exactly one refresh call', () async {
      fake.expireAccess();
      await Future.wait([c.auth.me(), c.auth.me()]);
      expect(fake.refreshCount, 1);
    });

    test(
      'change-password after access expiry sends the live refresh token',
      () async {
        fake.expireAccess();
        await c.auth.changePassword(
          current: FakeApi.ownerPassword,
          next: 'new-pass-123',
          refreshToken: (await c.tokens.refreshToken())!,
        );
        expect(fake.refreshCount, 1);
        expect(fake.user(FakeApi.ownerId)!.password, 'new-pass-123');
      },
    );

    test('a reused refresh token emits SessionExpired(token_reused)', () async {
      final stale = (await c.tokens.refreshToken())!;
      // Another holder rotates the token first.
      await StaffAuthApi(
        ApiClient(baseUrl: fake.baseUrl, http: fake.client),
      ).refresh(stale);
      fake.expireAccess();
      final events = <AuthEvent>[];
      final sub = c.tokens.events.listen(events.add);
      await expectLater(
        c.auth.me(),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)),
      );
      await pumpEventQueue();
      expect((events.single as SessionExpired).reason, 'token_reused');
      await sub.cancel();
    });
  });
}
