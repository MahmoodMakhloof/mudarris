import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

final base = Uri.parse('https://mudarris.online/api');

/// Hands out `access-<n>`; each refresh bumps n. Counts calls.
class FakeTokens implements TokenProvider {
  FakeTokens({this.access = 'access-1', this.refreshTo});
  String? access;
  String? refreshTo;
  int refreshCalls = 0;
  Completer<void>? gate;

  @override
  Future<String?> accessToken() async => access;

  @override
  Future<String?> refreshAfter401() async {
    refreshCalls++;
    if (gate != null) await gate!.future;
    access = refreshTo;
    return access;
  }
}

http.Response err(int status, String code, [String message = 'msg']) =>
    http.Response(
      jsonEncode({
        'error': {'code': code, 'message': message},
      }),
      status,
      headers: {'content-type': 'application/json'},
    );

http.Response ok(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('URL building (X1 / P3-1: path-prefixed base)', () {
    test('appends the path to the base path instead of replacing it', () async {
      final seen = <Uri>[];
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((r) async {
          seen.add(r.url);
          return ok({});
        }),
      );
      await api.send('POST', '/auth/login', json: {}, auth: AuthMode.none);
      await api.send('GET', 'students/abc', auth: AuthMode.none);
      await api.send(
        'GET',
        '/sync/pull',
        query: {'cursor': '5', 'limit': '500'},
        auth: AuthMode.none,
      );
      expect(seen[0].toString(), 'https://mudarris.online/api/auth/login');
      expect(seen[1].toString(), 'https://mudarris.online/api/students/abc');
      expect(
        seen[2].toString(),
        'https://mudarris.online/api/sync/pull?cursor=5&limit=500',
      );
    });

    test('a trailing slash on the base and a bare host both work', () async {
      final seen = <Uri>[];
      final mock = MockClient((r) async {
        seen.add(r.url);
        return ok({});
      });
      await ApiClient(
        baseUrl: Uri.parse('https://mudarris.online/api/'),
        http: mock,
      ).send('GET', '/auth/me', auth: AuthMode.none);
      await ApiClient(
        baseUrl: Uri.parse('http://10.0.2.2:3000'),
        http: mock,
      ).send('GET', '/auth/me', auth: AuthMode.none);
      expect(seen[0].toString(), 'https://mudarris.online/api/auth/me');
      expect(seen[1].toString(), 'http://10.0.2.2:3000/auth/me');
    });

    test('rejects a query string inside the path', () {
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((_) async => ok({})),
      );
      expect(
        () => api.send('GET', '/a?b=c', auth: AuthMode.none),
        throwsArgumentError,
      );
    });
  });

  group('request shape', () {
    test(
      'json body is UTF-8 JSON with content-type; staff bearer attached',
      () async {
        late http.Request seen;
        final api = ApiClient(
          baseUrl: base,
          http: MockClient((r) async {
            seen = r;
            return ok({'ok': true});
          }),
          tokens: FakeTokens(),
        );
        final res = await api.send('POST', '/x', json: {'name': 'أحمد'});
        expect(seen.method, 'POST');
        expect(seen.headers['authorization'], 'Bearer access-1');
        expect(seen.headers['content-type'], startsWith('application/json'));
        expect(seen.headers['accept'], 'application/json');
        expect(jsonDecode(utf8.decode(seen.bodyBytes)), {'name': 'أحمد'});
        expect(res.status, 200);
        expect(res.json, {'ok': true});
      },
    );

    test(
      'an explicit Family header passes through; none sends no authorization',
      () async {
        final seen = <http.Request>[];
        final api = ApiClient(
          baseUrl: base,
          http: MockClient((r) async {
            seen.add(r);
            return ok({});
          }),
          tokens: FakeTokens(access: 'dev-tok'),
        );
        await api.send(
          'GET',
          '/family/home',
          auth: AuthMode.none,
          headers: {'authorization': 'Family dev-tok'},
        );
        await api.send('GET', '/brand', auth: AuthMode.none);
        expect(seen[0].headers['authorization'], 'Family dev-tok');
        expect(seen[1].headers.containsKey('authorization'), isFalse);
      },
    );

    test('204 and 304 are not errors; empty body gives json null', () async {
      var n = 0;
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((r) async => http.Response('', n++ == 0 ? 204 : 304)),
      );
      expect((await api.send('POST', '/a', auth: AuthMode.none)).json, isNull);
      expect((await api.send('GET', '/b', auth: AuthMode.none)).status, 304);
    });
  });

  group('error mapping', () {
    test(
      'malformed JSON in a 2xx body throws a FormatException without the source',
      () async {
        const leaked = 'Qk3vY0Z9a1b2c3d4e5f6g7h8i9j0k1l2m3n4o5p6q7r';
        final api = ApiClient(
          baseUrl: base,
          http: MockClient(
            (_) async => http.Response('{"refreshToken":"$leaked"', 200),
          ),
        );
        final res = await api.send(
          'POST',
          '/auth/refresh',
          auth: AuthMode.none,
        );
        expect(
          () => res.json,
          throwsA(
            isA<FormatException>()
                .having((e) => e.message, 'message', 'Invalid JSON body')
                .having((e) => e.source, 'source', isNull)
                .having(
                  (e) => e.toString(),
                  'toString',
                  isNot(contains(leaked)),
                ),
          ),
        );
      },
    );

    test('{error:{code,message}} becomes ApiException', () async {
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((_) async => err(409, 'slug_taken', 'Slug taken')),
      );
      await expectLater(
        api.send('POST', '/a', auth: AuthMode.none),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.code, 'code', 'slug_taken')
              .having((e) => e.message, 'message', 'Slug taken'),
        ),
      );
    });

    test('non-JSON error body gives code http_<status>', () async {
      final api = ApiClient(
        baseUrl: base,
        http: MockClient(
          (_) async => http.Response('<html>Bad Gateway</html>', 502),
        ),
      );
      await expectLater(
        api.send('GET', '/a', auth: AuthMode.none),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 502)
              .having((e) => e.code, 'code', 'http_502'),
        ),
      );
    });

    test('JSON without an error object also gives http_<status>', () async {
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((_) async => ok({'message': 'nope'}, 418)),
      );
      await expectLater(
        api.send('GET', '/a', auth: AuthMode.none),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'http_418')),
      );
    });

    test('a transport failure throws NetworkException', () async {
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((_) async => throw http.ClientException('refused')),
      );
      await expectLater(
        api.send('GET', '/a', auth: AuthMode.none),
        throwsA(isA<NetworkException>()),
      );
    });

    test('a timeout throws NetworkException(isTimeout: true)', () async {
      final api = ApiClient(
        baseUrl: base,
        timeout: const Duration(milliseconds: 20),
        http: MockClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return ok({});
        }),
      );
      await expectLater(
        api.send('GET', '/a', auth: AuthMode.none),
        throwsA(
          isA<NetworkException>().having(
            (e) => e.isTimeout,
            'isTimeout',
            isTrue,
          ),
        ),
      );
    });

    test('toString() of an exception carrying a token redacts it', () {
      const refresh = 'Qk3vY0Z9a1b2c3d4e5f6g7h8i9j0k1l2m3n4o5p6q7r';
      expect(refresh.length, 43);
      const jwt =
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1In0.c2lnbmF0dXJlLXNpZ25hdHVyZQ';
      final e = ApiException(
        status: 401,
        code: 'invalid_token',
        message: 'bad {"refreshToken":"$refresh"} Bearer $jwt and $jwt',
      );
      final s = e.toString();
      expect(s, contains('invalid_token'));
      expect(s, contains('401'));
      expect(s, isNot(contains(refresh)));
      expect(s, isNot(contains(jwt)));
      expect(s, isNot(contains('c2lnbmF0dXJl')));
      final n = NetworkException('failed with Bearer $jwt');
      expect(n.toString(), isNot(contains(jwt)));
    });
  });

  group('401 handling (staff)', () {
    test('jsonBuilder is rebuilt for the retry after a refresh', () async {
      final tokens = FakeTokens(refreshTo: 'access-2');
      final seen = <String>[];
      var n = 0;
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((r) async {
          seen.add(utf8.decode(r.bodyBytes));
          return r.headers['authorization'] == 'Bearer access-1'
              ? err(401, 'unauthorized')
              : ok({});
        }),
        tokens: tokens,
      );
      await api.send('POST', '/x', jsonBuilder: () => {'attempt': ++n});
      expect(seen, ['{"attempt":1}', '{"attempt":2}']);
    });

    test('json and jsonBuilder together are rejected', () {
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((_) async => ok({})),
        tokens: FakeTokens(),
      );
      expect(
        () => api.send('POST', '/x', json: {}, jsonBuilder: () => {}),
        throwsArgumentError,
      );
    });

    test(
      'refreshes once, then retries the identical request with the new bearer',
      () async {
        final seen = <http.Request>[];
        final tokens = FakeTokens(refreshTo: 'access-2');
        final api = ApiClient(
          baseUrl: base,
          http: MockClient((r) async {
            seen.add(r);
            return r.headers['authorization'] == 'Bearer access-1'
                ? err(401, 'unauthorized')
                : ok({'done': true});
          }),
          tokens: tokens,
        );
        final res = await api.send(
          'POST',
          '/sync/commands',
          json: {
            'commands': [1, 2],
          },
          query: {'q': '1'},
          headers: {'x-extra': 'y'},
        );
        expect(res.json, {'done': true});
        expect(tokens.refreshCalls, 1);
        expect(seen, hasLength(2));
        expect(seen[1].headers['authorization'], 'Bearer access-2');
        expect(seen[1].method, seen[0].method);
        expect(seen[1].url, seen[0].url);
        expect(seen[1].bodyBytes, seen[0].bodyBytes);
        expect(seen[1].headers['x-extra'], 'y');
      },
    );

    test('a second 401 propagates and does not loop', () async {
      var calls = 0;
      final tokens = FakeTokens(refreshTo: 'access-2');
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((r) async {
          calls++;
          return err(401, 'unauthorized');
        }),
        tokens: tokens,
      );
      await expectLater(
        api.send('GET', '/a'),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)),
      );
      expect(calls, 2);
      expect(tokens.refreshCalls, 1);
    });

    test(
      'refresh returning null surfaces the original 401 without a retry',
      () async {
        var calls = 0;
        final tokens = FakeTokens(refreshTo: null);
        final api = ApiClient(
          baseUrl: base,
          http: MockClient((r) async {
            calls++;
            return err(401, 'unauthorized');
          }),
          tokens: tokens,
        );
        await expectLater(
          api.send('GET', '/a'),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'unauthorized'),
          ),
        );
        expect(calls, 1);
      },
    );

    test(
      'a 401 with a business code (invalid_token) is not refreshed',
      () async {
        var calls = 0;
        final tokens = FakeTokens(refreshTo: 'access-2');
        final api = ApiClient(
          baseUrl: base,
          http: MockClient((r) async {
            calls++;
            return err(401, 'invalid_token');
          }),
          tokens: tokens,
        );
        await expectLater(
          api.send('POST', '/auth/change-password', json: {}),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'invalid_token'),
          ),
        );
        expect(calls, 1);
        expect(tokens.refreshCalls, 0);
      },
    );

    test('AuthMode.none (even with a Family header) never refreshes', () async {
      final tokens = FakeTokens(refreshTo: 'access-2');
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((_) async => err(401, 'unauthorized')),
        tokens: tokens,
      );
      await expectLater(
        api.send('GET', '/a', auth: AuthMode.none),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        api.send(
          'GET',
          '/a',
          auth: AuthMode.none,
          headers: {'authorization': 'Family x'},
        ),
        throwsA(isA<ApiException>()),
      );
      expect(tokens.refreshCalls, 0);
    });

    test('concurrent 401s share one refresh (single-flight)', () async {
      final tokens = FakeTokens(refreshTo: 'access-2')
        ..gate = Completer<void>();
      final api = ApiClient(
        baseUrl: base,
        http: MockClient(
          (r) async => r.headers['authorization'] == 'Bearer access-1'
              ? err(401, 'unauthorized')
              : ok({'path': r.url.path}),
        ),
        tokens: tokens,
      );
      final a = api.send('GET', '/a');
      final b = api.send('GET', '/b');
      final c = api.send('GET', '/c');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      tokens.gate!.complete();
      final res = await Future.wait([a, b, c]);
      expect(res.map((r) => (r.json as Map)['path']), [
        '/api/a',
        '/api/b',
        '/api/c',
      ]);
      expect(tokens.refreshCalls, 1);
    });

    test(
      'a 401 on a token that was already replaced retries without refreshing',
      () async {
        final tokens = FakeTokens(refreshTo: 'access-3');
        final api = ApiClient(
          baseUrl: base,
          http: MockClient((r) async {
            if (r.headers['authorization'] == 'Bearer access-1') {
              // Someone else refreshed while this request was in flight.
              tokens.access = 'access-2';
              return err(401, 'unauthorized');
            }
            return ok({'auth': r.headers['authorization']});
          }),
          tokens: tokens,
        );
        final res = await api.send('GET', '/a');
        expect(res.json, {'auth': 'Bearer access-2'});
        expect(tokens.refreshCalls, 0);
      },
    );

    test('staff mode without a TokenProvider is a programming error', () {
      final api = ApiClient(
        baseUrl: base,
        http: MockClient((_) async => ok({})),
      );
      expect(() => api.send('GET', '/a'), throwsStateError);
    });
  });
}
