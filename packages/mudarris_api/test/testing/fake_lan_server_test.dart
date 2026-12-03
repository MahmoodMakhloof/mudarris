import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:test/test.dart';

const secret = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';
const tenant = '11111111-1111-4111-8111-111111111111';
const student = '35fb7514-0876-43c2-b873-091ac91b1a3a';
const examId = '8a1f2c3d-0000-4000-8000-0000000000e1';

void main() {
  late FakeLanServer lan;
  setUp(() async {
    lan = await FakeLanServer.start(
      tenantId: tenant,
      secrets: {
        'current': {'version': 1, 'secret': secret},
        'previous': null,
      },
      roster: [student],
    );
  });
  tearDown(() => lan.close());

  Future<String> challenge() async =>
      (jsonDecode((await http.get(lan.base.resolve('/auth/challenge'))).body)
              as Map)['nonce']
          as String;

  Future<http.Response> login(String id, String nonce, {String device = 'd1'}) {
    final ticket = lanTicket(secretB64url: secret, version: 1, studentId: id);
    return http.post(
      lan.base.resolve('/auth'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'studentId': id,
        'ticketVersion': 1,
        'deviceId': device,
        'nonce': nonce,
        'response': lanAuthResponse(
          ticketHex: ticket,
          examId: examId,
          nonce: nonce,
          deviceId: 'd1',
        ),
      }),
    );
  }

  test('answers the Phase 3 proof vector', () async {
    final r = await http.get(
      lan.base.resolve('/api/lan-proof?nonce=n-123&version=1'),
    );
    expect(r.statusCode, 200);
    expect(jsonDecode(r.body), {
      'tenantId': tenant,
      'version': 1,
      'proof':
          '4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e',
    });
    final bad = await http.get(
      lan.base.resolve('/api/lan-proof?nonce=n-123&version=9'),
    );
    expect(bad.statusCode, 404);
    expect(jsonDecode(bad.body), {'error': 'unknown_version'});
  });

  test('correct response gets a session; replayed nonce is 401', () async {
    final n = await challenge();
    expect(n.length, 22);
    final ok = await login(student, n);
    expect(ok.statusCode, 200);
    final body = jsonDecode(ok.body) as Map;
    expect(body['examUrl'], '/exam?s=${body['session']}');
    final replay = await login(student, n);
    expect(replay.statusCode, 401);
    expect(jsonDecode(replay.body), {'error': 'bad_ticket'});
  });

  test('wrong student or device is 401', () async {
    final other = '00000000-0000-4000-8000-000000000001';
    // Wrong student: response computed for another id than the one claimed.
    final n1 = await challenge();
    final ticket = lanTicket(
      secretB64url: secret,
      version: 1,
      studentId: other,
    );
    final r1 = await http.post(
      lan.base.resolve('/auth'),
      body: jsonEncode({
        'studentId': student,
        'ticketVersion': 1,
        'deviceId': 'd1',
        'nonce': n1,
        'response': lanAuthResponse(
          ticketHex: ticket,
          examId: examId,
          nonce: n1,
          deviceId: 'd1',
        ),
      }),
    );
    expect(r1.statusCode, 401);
    // Wrong device.
    final n2 = await challenge();
    expect((await login(student, n2, device: 'other-device')).statusCode, 401);
  });

  test('card code is 202 until approved, then 200', () async {
    Future<http.Response> card() => http.post(
      lan.base.resolve('/auth'),
      body: jsonEncode({'cardCode': 'C-1'}),
    );
    final w = await card();
    expect(w.statusCode, 202);
    expect(jsonDecode(w.body), {
      'status': 'awaiting_approval',
      'pollAfterMs': 2000,
    });
    lan.approveCard('C-1');
    expect((await card()).statusCode, 200);
  });

  Future<String> session() async {
    final n = await challenge();
    final r = await login(student, n);
    return (jsonDecode(r.body) as Map)['session'] as String;
  }

  Future<http.Response> presence(String event, {String? query, String? raw}) =>
      http.post(
        lan.base.resolve('/api/presence${query ?? ''}'),
        body: raw ?? jsonEncode({'event': event}),
      );

  test('records presence events (valid ?s=) and serves /exam', () async {
    final s = await session();
    for (final e in ['hidden', 'visible', 'multi_window', 'left_app']) {
      final r = await presence(e, query: '?s=$s');
      expect(r.statusCode, 200);
      expect(jsonDecode(r.body), {'ok': true});
    }
    expect(lan.presenceEvents, [
      'hidden',
      'visible',
      'multi_window',
      'left_app',
    ]);
    final page = await http.get(lan.base.resolve('/exam'));
    expect(page.headers['content-type'], contains('text/html'));
  });

  test('presence needs a valid session: 401 unauthorized otherwise', () async {
    final s = await session();
    for (final q in [null, '?s=nope', '?s=', '?t=nope']) {
      final r = await presence('hidden', query: q);
      expect(r.statusCode, 401, reason: '$q');
      expect(jsonDecode(r.body), {'error': 'unauthorized'});
    }
    expect(lan.presenceEvents, isEmpty);
    // ?t= and a Bearer header are the other accepted forms.
    expect((await presence('hidden', query: '?t=$s')).statusCode, 200);
    final bearer = await http.post(
      lan.base.resolve('/api/presence'),
      headers: {'authorization': 'Bearer $s'},
      body: jsonEncode({'event': 'visible'}),
    );
    expect(bearer.statusCode, 200);
    expect(lan.presenceEvents, ['hidden', 'visible']);
  });

  test('presence: unknown event or bad body is 400, huge body 413', () async {
    final s = await session();
    for (final raw in [
      jsonEncode({'event': 'nope'}),
      jsonEncode({'away': true}),
      'not json',
      '[]',
    ]) {
      final r = await presence('', query: '?s=$s', raw: raw);
      expect(r.statusCode, 400, reason: raw);
      expect(jsonDecode(r.body), {'error': 'bad_request'});
    }
    final big = await presence(
      '',
      query: '?s=$s',
      raw: jsonEncode({'event': 'hidden', 'pad': 'x' * 70000}),
    );
    expect(big.statusCode, 413);
    expect(jsonDecode(big.body), {'error': 'too_large'});
    expect(lan.presenceEvents, isEmpty);
  });

  test('challenge: 11th request in 10 s is 429 rate_limited', () async {
    var t = DateTime.utc(2026, 12, 3, 12);
    final l2 = await FakeLanServer.start(
      tenantId: tenant,
      secrets: {
        'current': {'version': 1, 'secret': secret},
      },
      now: () => t,
    );
    addTearDown(l2.close);
    Future<http.Response> ch() => http.get(l2.base.resolve('/auth/challenge'));
    for (var i = 0; i < 10; i++) {
      expect((await ch()).statusCode, 200);
    }
    final r = await ch();
    expect(r.statusCode, 429);
    final body = jsonDecode(r.body) as Map;
    expect(body['error'], 'rate_limited');
    expect(body['retryAfter'], isA<int>());
    expect(r.headers['retry-after'], '${body['retryAfter']}');
    expect(body['retryAfter'], inInclusiveRange(1, 10));
    // A refused request does not issue a nonce; the window moves on.
    t = t.add(const Duration(seconds: 11));
    expect((await ch()).statusCode, 200);
  });

  test('lockout is 429 too_many_attempts with Retry-After', () async {
    for (var i = 0; i < 5; i++) {
      final n = await challenge();
      expect((await login(student, n, device: 'bad')).statusCode, 401);
    }
    final n = await challenge();
    final r = await login(student, n);
    expect(r.statusCode, 429);
    final body = jsonDecode(r.body) as Map;
    expect(body['error'], 'too_many_attempts');
    expect(body['retryAfter'], inInclusiveRange(1, 600));
    expect(r.headers['retry-after'], '${body['retryAfter']}');
  });

  test('/exam takes the session in ?s= and serves the page', () async {
    final s = await session();
    final r = await http.get(lan.base.resolve('/exam?s=$s'));
    expect(r.statusCode, 200);
    expect(r.headers['content-type'], contains('text/html'));
    expect(r.body, contains('data-session="$s"'));
    // The page itself checks the token; a missing one is still the page.
    expect((await http.get(lan.base.resolve('/exam'))).statusCode, 200);
  });

  test('/done serves a small page with the reason', () async {
    for (final reason in ['submitted', 'timed_out', 'blocked', 'ended']) {
      final r = await http.get(lan.base.resolve('/done?s=abc&reason=$reason'));
      expect(r.statusCode, 200);
      expect(r.headers['content-type'], contains('text/html'));
      expect(r.body, contains('data-reason="$reason"'));
    }
    // Anything else is not echoed.
    final odd = await http.get(lan.base.resolve('/done?reason=%3Cscript%3E'));
    expect(odd.statusCode, 200);
    expect(odd.body, isNot(contains('<script>')));
    expect(odd.body, contains('data-reason="ended"'));
  });

  test('beacon goes to the configured UDP port', () async {
    final rx = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final l2 = await FakeLanServer.start(
      tenantId: tenant,
      secrets: {
        'current': {'version': 1, 'secret': secret},
      },
      beaconPort: rx.port,
    );
    final got = rx
        .where((e) => e == RawSocketEvent.read)
        .map((_) => rx.receive())
        .firstWhere((d) => d != null);
    await l2.beacon();
    final msg = jsonDecode(utf8.decode((await got)!.data)) as Map;
    expect(msg['app'], 'mudarris-exam/1');
    expect(msg['port'], l2.base.port);
    expect(msg['tenantId'], tenant);
    rx.close();
    await l2.close();
  });
}
