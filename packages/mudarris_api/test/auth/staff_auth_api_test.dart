import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

final base = Uri.parse('https://mudarris.online/api');

const uid = '0193a1b2-0000-7000-8000-000000000001';
const tid = '0193a1b2-0000-7000-8000-000000000002';

Map<String, Object?> sessionJson({bool? mustChange}) => {
  'accessToken': 'acc-1',
  'refreshToken': 'ref-1',
  'user': {'id': uid, 'email': 'a@b.co', 'displayName': 'أحمد'},
  'tenant': {'id': tid, 'displayName': 'مستر أحمد'},
  'mustChangePassword': ?mustChange,
};

http.Response ok(Object? body, [int status = 200]) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response err(int status, String code) => http.Response(
  jsonEncode({
    'error': {'code': code, 'message': code},
  }),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, Object?> body(http.Request r) =>
    (jsonDecode(utf8.decode(r.bodyBytes)) as Map).cast<String, Object?>();

class StaticTokens implements TokenProvider {
  StaticTokens([this.access = 'acc-1']);
  final String? access;
  @override
  Future<String?> accessToken() async => access;
  @override
  Future<String?> refreshAfter401() async => null;
}

class MemoryStore implements RefreshTokenStore {
  String? value;
  final writes = <String>[];
  int deletes = 0;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String refreshToken) async {
    await Future<void>.delayed(Duration.zero);
    writes.add(refreshToken);
    value = refreshToken;
  }

  @override
  Future<void> delete() async {
    deletes++;
    value = null;
  }
}

void main() {
  group('StaffAuthApi', () {
    late List<http.Request> seen;
    late http.Response Function(http.Request) reply;
    late StaffAuthApi auth;

    setUp(() {
      seen = [];
      reply = (_) => ok({});
      auth = StaffAuthApi(
        ApiClient(
          baseUrl: base,
          http: MockClient((r) async {
            seen.add(r);
            return reply(r);
          }),
          tokens: StaticTokens(),
        ),
      );
    });

    test(
      'login posts {email,password,deviceName} to /auth/login and parses the session',
      () async {
        reply = (_) => ok(sessionJson(mustChange: true));
        final s = await auth.login(
          'a@b.co',
          'secret-pw',
          deviceName: 'Pixel 7',
        );
        final r = seen.single;
        expect(r.method, 'POST');
        expect(r.url.toString(), 'https://mudarris.online/api/auth/login');
        expect(r.headers.containsKey('authorization'), isFalse);
        expect(body(r), {
          'email': 'a@b.co',
          'password': 'secret-pw',
          'deviceName': 'Pixel 7',
        });
        expect(s.tokens.accessToken, 'acc-1');
        expect(s.tokens.refreshToken, 'ref-1');
        expect(s.user.id, uid);
        expect(s.user.email, 'a@b.co');
        expect(s.user.displayName, 'أحمد');
        expect(s.tenant.id, tid);
        expect(s.tenant.displayName, 'مستر أحمد');
        expect(s.mustChangePassword, isTrue);
      },
    );

    test('login omits deviceName when null', () async {
      reply = (_) => ok(sessionJson(mustChange: false));
      final s = await auth.login('a@b.co', 'pw');
      expect(body(seen.single), {'email': 'a@b.co', 'password': 'pw'});
      expect(s.mustChangePassword, isFalse);
    });

    test(
      '401 invalid_credentials throws ApiException(code: invalid_credentials)',
      () async {
        reply = (_) => err(401, 'invalid_credentials');
        await expectLater(
          auth.login('a@b.co', 'bad'),
          throwsA(
            isA<ApiException>()
                .having((e) => e.code, 'code', 'invalid_credentials')
                .having((e) => e.status, 'status', 401),
          ),
        );
        expect(seen, hasLength(1));
      },
    );

    test(
      'a malformed session body is a FormatException, not a crash',
      () async {
        reply = (_) => ok({'accessToken': 'x'});
        await expectLater(auth.login('a@b.co', 'pw'), throwsFormatException);
      },
    );

    test(
      'signup posts to /auth/signup and treats absent mustChangePassword as false',
      () async {
        reply = (_) => ok(sessionJson(), 201);
        final s = await auth.signup(
          email: 'a@b.co',
          password: 'longpassword',
          displayName: 'أحمد',
          teacherName: 'مستر أحمد',
          acceptTerms: true,
        );
        expect(seen.single.url.path, '/api/auth/signup');
        expect(body(seen.single), {
          'email': 'a@b.co',
          'password': 'longpassword',
          'displayName': 'أحمد',
          'teacherName': 'مستر أحمد',
          'acceptTerms': true,
        });
        expect(s.mustChangePassword, isFalse);
        await auth.signup(
          email: 'a@b.co',
          password: 'longpassword',
          displayName: 'أحمد',
          teacherName: 'مستر أحمد',
          acceptTerms: true,
          phone: '01012345678',
        );
        expect(body(seen.last)['phone'], '01012345678');
      },
    );

    test('signup without accepted terms fails before any request', () async {
      reply = (_) => ok(sessionJson(), 201);
      await expectLater(
        auth.signup(
          email: 'a@b.co',
          password: 'longpassword',
          displayName: 'أحمد',
          teacherName: 'مستر أحمد',
          acceptTerms: false,
        ),
        throwsArgumentError,
      );
      expect(seen, isEmpty);
    });

    test(
      'refresh posts {refreshToken} without authorization and parses the pair',
      () async {
        reply = (_) => ok({'accessToken': 'acc-2', 'refreshToken': 'ref-2'});
        final p = await auth.refresh('ref-1');
        expect(seen.single.url.path, '/api/auth/refresh');
        expect(seen.single.headers.containsKey('authorization'), isFalse);
        expect(body(seen.single), {'refreshToken': 'ref-1'});
        expect(p.accessToken, 'acc-2');
        expect(p.refreshToken, 'ref-2');
      },
    );

    test('refresh token_reused surfaces as ApiException', () async {
      reply = (_) => err(401, 'token_reused');
      await expectLater(
        auth.refresh('ref-1'),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'token_reused'),
        ),
      );
    });

    test('logout sends refreshToken and pushToken; accepts 204', () async {
      reply = (_) => ok(null, 204);
      await auth.logout('ref-1', pushToken: 'fcm-abc');
      await auth.logout('ref-1');
      expect(seen[0].url.path, '/api/auth/logout');
      expect(seen[0].headers.containsKey('authorization'), isFalse);
      expect(body(seen[0]), {'refreshToken': 'ref-1', 'pushToken': 'fcm-abc'});
      expect(body(seen[1]), {'refreshToken': 'ref-1'});
    });

    test(
      'changePassword sends the wire names currentPassword/newPassword (P3-14)',
      () async {
        reply = (_) => ok(null, 204);
        await auth.changePassword(
          current: 'old-pass',
          next: 'new-password',
          refreshToken: 'ref-1',
        );
        final r = seen.single;
        expect(r.url.path, '/api/auth/change-password');
        expect(r.headers['authorization'], 'Bearer acc-1');
        expect(body(r), {
          'currentPassword': 'old-pass',
          'newPassword': 'new-password',
          'refreshToken': 'ref-1',
        });
      },
    );

    test(
      'changePassword rejects a new password outside 8..200 before sending',
      () async {
        expect(
          () => auth.changePassword(
            current: 'x',
            next: '1234567',
            refreshToken: 'r',
          ),
          throwsArgumentError,
        );
        expect(
          () => auth.changePassword(
            current: 'x',
            next: 'a' * 201,
            refreshToken: 'r',
          ),
          throwsArgumentError,
        );
        expect(seen, isEmpty);
      },
    );

    test('changePassword wrong_password is a 400 ApiException', () async {
      reply = (_) => err(400, 'wrong_password');
      await expectLater(
        auth.changePassword(
          current: 'bad',
          next: 'new-password',
          refreshToken: 'ref-1',
        ),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'wrong_password'),
        ),
      );
    });

    test('me maps sub/tid/role/perms to Claims', () async {
      reply = (_) => ok({
        'sub': uid,
        'tid': tid,
        'role': 'cashier',
        'perms': ['collect_payments', 'view_payments'],
      });
      final c = await auth.me();
      expect(seen.single.method, 'GET');
      expect(seen.single.url.path, '/api/auth/me');
      expect(seen.single.headers['authorization'], 'Bearer acc-1');
      expect(c.userId, uid);
      expect(c.tenantId, tid);
      expect(c.role, 'cashier');
      expect(c.perms, ['collect_payments', 'view_payments']);
    });

    test('403 must_change_password surfaces as ApiException', () async {
      reply = (_) => err(403, 'must_change_password');
      await expectLater(
        auth.me(),
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', 'must_change_password')
              .having((e) => e.status, 'status', 403),
        ),
      );
    });

    test('requestPasswordReset posts {email} and accepts 202', () async {
      reply = (_) => ok({'status': 'sent'}, 202);
      expect(await auth.requestPasswordReset('a@b.co'), isTrue);
      expect(seen.single.url.path, '/api/auth/password-reset/request');
      expect(seen.single.headers.containsKey('authorization'), isFalse);
      expect(body(seen.single), {'email': 'a@b.co'});
    });

    test(
      'requestPasswordReset: no mail comes from a server that sends none',
      () async {
        reply = (_) => ok({'status': 'email_off'}, 202);
        expect(await auth.requestPasswordReset('a@b.co'), isFalse);
      },
    );
  });

  group('PermissionSet', () {
    test('has() reads perms; owner has every perm', () {
      final cashier = PermissionSet.fromClaims(
        const Claims(
          userId: uid,
          tenantId: tid,
          role: 'cashier',
          perms: ['collect_payments'],
        ),
      );
      expect(cashier.has('collect_payments'), isTrue);
      expect(cashier.has('manage_employees'), isFalse);
      final owner = PermissionSet.fromClaims(
        const Claims(userId: uid, tenantId: tid, role: 'owner', perms: []),
      );
      expect(owner.has('manage_employees'), isTrue);
      expect(owner.has('anything_at_all'), isTrue);
    });
  });

  group('StaffTokenManager (rotating refresh, single-flight)', () {
    late MemoryStore store;
    late List<http.Request> seen;
    late http.Response Function(http.Request) reply;
    late StaffTokenManager tokens;
    late ApiClient api;
    late StaffAuthApi auth;
    final expired = <ApiException>[];

    setUp(() {
      store = MemoryStore();
      seen = [];
      expired.clear();
      reply = (_) => ok({});
      late StaffAuthApi authRef;
      tokens = StaffTokenManager(
        store: store,
        refresh: (t) => authRef.refresh(t),
        onSessionExpired: expired.add,
      );
      api = ApiClient(
        baseUrl: base,
        http: MockClient((r) async {
          seen.add(r);
          return reply(r);
        }),
        tokens: tokens,
      );
      auth = authRef = StaffAuthApi(
        api,
        currentRefreshToken: tokens.refreshToken,
      );
    });

    test(
      'setSession persists the refresh token before exposing the access token',
      () async {
        final f = tokens.setSession(
          const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1'),
        );
        expect(await tokens.accessToken(), isNull);
        await f;
        expect(store.value, 'ref-1');
        expect(await tokens.accessToken(), 'acc-1');
      },
    );

    test(
      'a 401 rotates once, persists the new refresh token before the retry uses the new access',
      () async {
        await tokens.setSession(
          const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1'),
        );
        var refreshes = 0;
        reply = (r) {
          if (r.url.path == '/api/auth/refresh') {
            refreshes++;
            expect(body(r), {'refreshToken': 'ref-1'});
            return ok({'accessToken': 'acc-2', 'refreshToken': 'ref-2'});
          }
          if (r.headers['authorization'] == 'Bearer acc-2') {
            // The rotated token is already durable when the new access is first used.
            expect(store.value, 'ref-2');
            return ok({'path': r.url.path});
          }
          return err(401, 'unauthorized');
        };
        final results = await Future.wait([
          api.send('GET', '/a'),
          api.send('GET', '/b'),
          api.send('GET', '/c'),
        ]);
        expect(results.map((r) => (r.json as Map)['path']), [
          '/api/a',
          '/api/b',
          '/api/c',
        ]);
        expect(refreshes, 1);
        expect(store.writes, ['ref-1', 'ref-2']);
        expect(await tokens.accessToken(), 'acc-2');
      },
    );

    test('token_reused on refresh clears the session and reports it', () async {
      await tokens.setSession(
        const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1'),
      );
      reply = (r) => r.url.path == '/api/auth/refresh'
          ? err(401, 'token_reused')
          : err(401, 'unauthorized');
      await expectLater(
        api.send('GET', '/a'),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'unauthorized'),
        ),
      );
      expect(await tokens.accessToken(), isNull);
      expect(store.value, isNull);
      expect(expired.single.code, 'token_reused');
    });

    test(
      'a network failure during refresh propagates and keeps the session',
      () async {
        await tokens.setSession(
          const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1'),
        );
        final mgr = StaffTokenManager(
          store: store,
          refresh: (_) async => throw NetworkException('offline'),
          onSessionExpired: expired.add,
        );
        await mgr.setSession(
          const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1'),
        );
        await expectLater(
          mgr.refreshAfter401(),
          throwsA(isA<NetworkException>()),
        );
        expect(store.value, 'ref-1');
        expect(await mgr.accessToken(), 'acc-1');
        expect(expired, isEmpty);
      },
    );

    test(
      'no stored refresh token means refreshAfter401 returns null',
      () async {
        expect(await tokens.refreshAfter401(), isNull);
        expect(seen, isEmpty);
      },
    );

    test(
      'a refresh that started before clear() does not resurrect the session',
      () async {
        await tokens.setSession(
          const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1'),
        );
        final gate = Completer<void>();
        final mgr = StaffTokenManager(
          store: store,
          refresh: (_) async {
            await gate.future;
            return const TokenPair(accessToken: 'acc-2', refreshToken: 'ref-2');
          },
        );
        await mgr.setSession(
          const TokenPair(accessToken: 'acc-1', refreshToken: 'ref-1'),
        );
        final f = mgr.refreshAfter401();
        await mgr.clear();
        gate.complete();
        expect(await f, isNull);
        expect(await mgr.accessToken(), isNull);
        expect(store.value, isNull);
      },
    );

    test(
      'change-password after an expired access token: the retry carries the rotated RT2',
      () async {
        await tokens.setSession(
          const TokenPair(accessToken: 'acc-1', refreshToken: 'RT1'),
        );
        final bodies = <Map<String, Object?>>[];
        reply = (r) {
          if (r.url.path == '/api/auth/refresh') {
            expect(body(r), {'refreshToken': 'RT1'});
            return ok({'accessToken': 'acc-2', 'refreshToken': 'RT2'});
          }
          bodies.add(body(r));
          if (r.headers['authorization'] == 'Bearer acc-1') {
            return err(401, 'unauthorized');
          }
          // Server: only the live (unrotated) token is accepted.
          return body(r)['refreshToken'] == 'RT2'
              ? ok(null, 204)
              : err(401, 'invalid_token');
        };
        await auth.changePassword(
          current: 'temp-pass',
          next: 'new-password',
          refreshToken: 'RT1',
        );
        expect(bodies, hasLength(2));
        expect(bodies[0]['refreshToken'], 'RT1');
        expect(bodies[1], {
          'currentPassword': 'temp-pass',
          'newPassword': 'new-password',
          'refreshToken': 'RT2',
        });
      },
    );

    test('auth api wiring is usable for login then setSession', () async {
      reply = (_) => ok(sessionJson(mustChange: false));
      final s = await auth.login('a@b.co', 'pw');
      await tokens.setSession(s.tokens);
      expect(store.value, 'ref-1');
    });
  });
}
