import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/features/lan_exam/lan_client.dart';
import 'package:mudarris_family/features/lan_exam/lan_discovery.dart';

import 'lan_harness.dart';

void main() {
  group('verify', () {
    test('right secret: verified', () async {
      final h = LanHarness();
      await h.setUp();
      addTearDown(h.tearDown);
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        isVerified(),
      );
      expect(h.lanHttp.log.single.url.path, '/api/lan-proof');
    });

    test('wrong secret: failed', () async {
      final h = LanHarness();
      await h.setUp(serverSecret: testBytes(3));
      addTearDown(h.tearDown);
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        VerifyResult.failed,
      );
    });

    test('no challenges: unverified, and the server is never asked', () async {
      final h = LanHarness();
      await h.setUp(fetch: false);
      addTearDown(h.tearDown);
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        VerifyResult.unverified,
      );
      expect(h.lanHttp.log, isEmpty);
    });

    test(
      'rotation: server holds only v1, credentials v2 and v1 -> v1 works',
      () async {
        final h = LanHarness();
        final v1 = testBytes(1), v2 = testBytes(2);
        await h.setUp(serverSecret: v1, fetch: false);
        addTearDown(h.tearDown);
        await h.putCredentials(secrets: {2: v2, 1: v1});
        expect(
          await h.client.verify(h.lan, entryId: h.entry.entryId),
          isVerified(),
        );
        final asked = h.lanHttp.log.map(
          (e) => e.url.queryParameters['version'],
        );
        expect(asked, ['2', '1']); // newest first, then the fallback
      },
    );

    test('every version unknown to the server: unknownVersion', () async {
      final h = LanHarness();
      await h.setUp(fetch: false); // server has v1 only
      addTearDown(h.tearDown);
      await h.putCredentials(secrets: {5: testBytes(5), 4: testBytes(4)});
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        VerifyResult.unknownVersion,
      );
    });

    test(
      'a challenge is never reused: nonces differ, then it runs dry',
      () async {
        final h = LanHarness();
        await h.setUp();
        addTearDown(h.tearDown);
        for (var i = 0; i < 10; i++) {
          expect(
            await h.client.verify(h.lan, entryId: h.entry.entryId),
            isVerified(),
          );
        }
        final nonces = h.lanHttp.log
            .map((e) => e.url.queryParameters['nonce'])
            .toSet();
        expect(nonces, hasLength(10));
        expect(
          await h.client.verify(h.lan, entryId: h.entry.entryId),
          VerifyResult.unverified,
        );
        expect(h.lanHttp.log, hasLength(10));
      },
    );

    test('a proof for another tenant is failed', () async {
      final h = LanHarness();
      await h.setUp();
      addTearDown(h.tearDown);
      final other = LanServer(
        ip: fakeLanIp,
        port: h.lan.port,
        tenantId: 'tB',
        examId: h.lan.examId,
      );
      expect(
        await h.client.verify(other, entryId: h.entry.entryId),
        VerifyResult.failed,
      );
      // The server answering with a different tenantId is failed too.
      // A correct proof, but the server claims another tenant.
      h.lanHttp.intercept = (r, b) => http.Response(
        jsonEncode({
          'tenantId': 'tB',
          'version': 1,
          'proof': lanProof(
            secretB64url: b64(h.fake.lanSecret('tA')),
            version: 1,
            nonce: r.url.queryParameters['nonce']!,
          ),
        }),
        200,
      );
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        VerifyResult.failed,
      );
    });

    test('network error, timeout or 5xx is unreachable, not failed', () async {
      final h = LanHarness();
      await h.setUp();
      addTearDown(h.tearDown);
      h.lanHttp.intercept = (r, b) => throw http.ClientException('down');
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        VerifyResult.unreachable,
      );
      h.lanHttp.intercept = (r, b) => throw TimeoutException('slow');
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        VerifyResult.unreachable,
      );
      h.lanHttp.intercept = (r, b) => http.Response('oops', 503);
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        VerifyResult.unreachable,
      );
      h.lanHttp.intercept = (r, b) => http.Response('{"error":"x"}', 404);
      expect(
        await h.client.verify(h.lan, entryId: h.entry.entryId),
        VerifyResult.unreachable,
      );
    });

    test(
      'rotation then login: exactly one POST /auth, with the verified version',
      () async {
        final h = LanHarness();
        final v1 = testBytes(1), v2 = testBytes(2);
        await h.setUp(serverSecret: v1, fetch: false);
        addTearDown(h.tearDown);
        await h.putCredentials(secrets: {2: v2, 1: v1});
        final v = await h.client.verify(h.lan, entryId: h.entry.entryId);
        expect(v, isVerified(1));
        final r = await h.client.login(h.lan, h.entry, version: v.version);
        expect(r.kind, LoginKind.session);
        final posts = h.lanHttp.log
            .where((e) => e.url.path == '/auth')
            .toList();
        expect(posts, hasLength(1));
        expect((jsonDecode(posts.single.body) as Map)['ticketVersion'], 1);
      },
    );

    test('unverified path: falls back one version on 401, no more', () async {
      final h = LanHarness();
      final v1 = testBytes(1);
      await h.setUp(serverSecret: v1, fetch: false);
      addTearDown(h.tearDown);
      await h.putCredentials(
        secrets: {3: testBytes(3), 2: testBytes(2), 1: v1},
      );
      final r = await h.client.login(h.lan, h.entry);
      // v3 and v2 are unknown to the server; the cap of two attempts stops
      // before v1.
      expect(r.kind, LoginKind.badTicket);
      expect(h.lanHttp.log.where((e) => e.url.path == '/auth'), hasLength(2));
      // With v2 and v1 only, the one fallback reaches v1.
      await h.putCredentials(secrets: {2: testBytes(2), 1: v1});
      expect((await h.client.login(h.lan, h.entry)).kind, LoginKind.session);
    });

    test('non-private host refused', () async {
      final h = LanHarness();
      await h.setUp();
      addTearDown(h.tearDown);
      const s = LanServer(
        ip: '8.8.8.8',
        port: 8080,
        tenantId: 'tA',
        examId: 'e',
      );
      await expectLater(
        h.client.verify(s, entryId: h.entry.entryId),
        throwsA(isA<LanProtocolException>()),
      );
      await expectLater(
        h.client.login(s, h.entry),
        throwsA(isA<LanProtocolException>()),
      );
    });
  });

  group('login', () {
    test(
      'succeeds against FakeLanServer and the ticket never goes out',
      () async {
        final h = LanHarness();
        await h.setUp();
        addTearDown(h.tearDown);
        final ticket = (await h.store.ticket(h.entry.entryId, 1))!;
        final r = await h.client.login(h.lan, h.entry);
        expect(r.kind, LoginKind.session);
        expect(r.examUrl!.path, '/exam');
        expect(r.examUrl!.queryParameters['s'], r.sessionToken);
        expect(r.examUrl!.host, fakeLanIp);
        // Challenge then POST /auth with exactly the protocol fields.
        expect(h.lanHttp.log.map((e) => '${e.method} ${e.url.path}'), [
          'GET /auth/challenge',
          'POST /auth',
        ]);
        final body =
            jsonDecode(h.lanHttp.log.last.body) as Map<String, dynamic>;
        expect(body.keys.toSet(), {
          'studentId',
          'ticketVersion',
          'deviceId',
          'nonce',
          'response',
        });
        expect(body['deviceId'], await LanDeviceId(h.kv).get());
        expect(body['deviceId'], isNot(await h.keyring.token(h.entry.entryId)));
        expect(h.lanHttp.everything, isNot(contains(ticket)));
        expect(h.lanHttp.everything, isNot(contains('"ticket"')));
        expect(
          body['response'],
          lanAuthResponse(
            ticketHex: ticket,
            examId: h.lan.examId,
            nonce: body['nonce'] as String,
            deviceId: body['deviceId'] as String,
          ),
        );
        expect(r.toString(), isNot(contains(r.sessionToken!)));
      },
    );

    test('device id is generated once and kept', () async {
      final h = LanHarness();
      await h.setUp();
      addTearDown(h.tearDown);
      final a = await LanDeviceId(h.kv).get();
      expect(a, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(await LanDeviceId(h.kv).get(), a);
      expect(h.kv.map['lan_device_id'], a);
    });

    test(
      '202 polls every pollAfterMs with a fresh nonce until a session',
      () async {
        final h = LanHarness();
        await h.setUp();
        addTearDown(h.tearDown);
        var posts = 0;
        h.lanHttp.intercept = (r, b) {
          if (r.method == 'POST' && r.url.path == '/auth' && ++posts <= 2) {
            return http.Response(
              jsonEncode({'status': 'awaiting_approval', 'pollAfterMs': 1500}),
              202,
            );
          }
          return null;
        };
        var awaiting = 0;
        final r = await h.client.login(
          h.lan,
          h.entry,
          onAwaitingApproval: (_) => awaiting++,
        );
        expect(r.kind, LoginKind.session);
        expect(awaiting, 2);
        expect(h.delays, [
          const Duration(milliseconds: 1500),
          const Duration(milliseconds: 1500),
        ]);
        final challenges = h.lanHttp.log
            .where((e) => e.url.path == '/auth/challenge')
            .length;
        expect(challenges, 3); // every poll re-runs challenge + POST
        final nonces = h.lanHttp.log
            .where((e) => e.url.path == '/auth')
            .map((e) => (jsonDecode(e.body) as Map)['nonce'])
            .toSet();
        expect(nonces, hasLength(3));
        final ticket = (await h.store.ticket(h.entry.entryId, 1))!;
        expect(h.lanHttp.everything, isNot(contains(ticket)));
      },
    );

    test(
      'another phone holds the exam: this one waits for the teacher, then goes on',
      () async {
        final h = LanHarness();
        await h.setUp();
        addTearDown(h.tearDown);
        var posts = 0;
        h.lanHttp.intercept = (r, b) =>
            r.method == 'POST' && r.url.path == '/auth' && ++posts <= 2
            ? http.Response('{"error":"already_in_exam"}', 403)
            : null;
        final asked = <bool>[];
        final r = await h.client.login(
          h.lan,
          h.entry,
          onAwaitingApproval: asked.add,
        );
        expect(r.kind, LoginKind.session);
        expect(asked, [true, true]);
        expect(h.delays, everyElement(const Duration(seconds: 3)));
        // Only the first one is a new request to the teacher.
        final waiting = [
          for (final e in h.lanHttp.log)
            if (e.url.path == '/auth') (jsonDecode(e.body) as Map)['waiting'],
        ];
        expect(waiting, [null, true, true]);
      },
    );

    test('a refusal ends the wait', () async {
      final h = LanHarness();
      await h.setUp();
      addTearDown(h.tearDown);
      var posts = 0;
      h.lanHttp.intercept = (r, b) => r.url.path != '/auth'
          ? null
          : ++posts == 1
          ? http.Response('{"status":"awaiting_approval"}', 202)
          : http.Response('{"error":"rejected"}', 403);
      final r = await h.client.login(h.lan, h.entry);
      expect(r.kind, LoginKind.rejected);
      expect(posts, 2);
    });

    test('a student off the roster waits (202) until the wait cap', () async {
      final h = LanHarness();
      await h.setUp(onRoster: false);
      addTearDown(h.tearDown);
      final c = LanClient(
        http: h.lanHttp,
        store: h.store,
        deviceId: LanDeviceId(h.kv),
        delay: (d) async {},
        maxWait: const Duration(seconds: 7),
      );
      final r = await c.login(h.lan, h.entry);
      expect(r.kind, LoginKind.awaitingApproval);
    });

    test('cancel stops the polling', () async {
      final h = LanHarness();
      await h.setUp(onRoster: false);
      addTearDown(h.tearDown);
      var n = 0;
      final r = await h.client.login(
        h.lan,
        h.entry,
        isCancelled: () => ++n > 2,
      );
      expect(r.kind, LoginKind.awaitingApproval);
    });

    test(
      'card approval flow of the fake: 202 then 200 (browser path)',
      () async {
        final h = LanHarness();
        await h.setUp();
        addTearDown(h.tearDown);
        Future<http.Response> post() => http.post(
          h.server!.base.replace(path: '/auth'),
          body: jsonEncode({'cardCode': 'ABCD2345'}),
        );
        expect((await post()).statusCode, 202);
        h.server!.approveCard('ABCD2345');
        expect((await post()).statusCode, 200);
      },
    );

    test(
      'wrong ticket: badTicket; exam not running; 429 rateLimited',
      () async {
        final h = LanHarness();
        await h.setUp();
        addTearDown(h.tearDown);
        // Corrupt the stored ticket.
        final row = (await h.db.query('lan_credentials')).single;
        final body = jsonDecode(row['body']! as String) as Map<String, dynamic>;
        (body['tickets'] as List).first['ticket'] = '00' * 32;
        await h.db.update(
          'lan_credentials',
          {'body': jsonEncode(body)},
          where: 'entry_id = ?',
          whereArgs: [h.entry.entryId],
        );
        expect(
          (await h.client.login(h.lan, h.entry)).kind,
          LoginKind.badTicket,
        );
        h.server!.examRunning = false;
        expect(
          (await h.client.login(h.lan, h.entry)).kind,
          LoginKind.examNotRunning,
        );
        h.lanHttp.intercept = (r, b) => r.url.path == '/auth'
            ? http.Response(
                '{"error":"too_many_attempts","retryAfter":60}',
                429,
              )
            : null;
        expect(
          (await h.client.login(h.lan, h.entry)).kind,
          LoginKind.rateLimited,
        );
      },
    );

    test('real lockout after 5 failures is rateLimited', () async {
      final h = LanHarness();
      await h.setUp();
      addTearDown(h.tearDown);
      await h.db.update('lan_credentials', {
        'body': (await h.db.query('lan_credentials')).single['body']!
            .toString()
            .replaceAll((await h.store.ticket(h.entry.entryId, 1))!, '00' * 32),
      });
      for (var i = 0; i < 5; i++) {
        expect(
          (await h.client.login(h.lan, h.entry)).kind,
          LoginKind.badTicket,
        );
      }
      expect(
        (await h.client.login(h.lan, h.entry)).kind,
        LoginKind.rateLimited,
      );
    });
  });
}
