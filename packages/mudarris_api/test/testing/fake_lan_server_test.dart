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

  test('records presence events and serves /exam', () async {
    for (final e in ['hidden', 'visible']) {
      final r = await http.post(
        lan.base.resolve('/api/presence'),
        body: jsonEncode({'event': e}),
      );
      expect(r.statusCode, 200);
    }
    expect(lan.presenceEvents, ['hidden', 'visible']);
    final page = await http.get(lan.base.resolve('/exam'));
    expect(page.headers['content-type'], contains('text/html'));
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
