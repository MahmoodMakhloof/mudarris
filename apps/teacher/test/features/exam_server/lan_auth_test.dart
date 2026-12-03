import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/exam_server/data/lan_auth.dart';
import 'package:mudarris_teacher/features/exam_server/data/lan_secret_store.dart';

import '../../support/memory_kv.dart';

// The values of docs/LAN_EXAM_PROTOCOL.md "Test vectors".
const _tenant = '00000000-0000-4000-8000-0000000000aa';
const _secret1 = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8'; // bytes 0..31
const _secret2 = 'HB0eHyAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs'; // bytes 28..59
const _student = '35fb7514-0876-43c2-b873-091ac91b1a3a';
const _other = '5a1c0f10-2b6e-4f43-9d0e-6c1f0a3b7d21';
const _exam = '8a1f2c3d-0000-4000-8000-0000000000e1';
const _device = 'device-7f3a';
const _fixedNonce = 'Zm9vYmFyYmF6cXV4MTIzNA';
const _ticketV1 =
    '4ed4fc2a5fe52b58230ae1fd196392ba390d72b04a4d75c30e9d9a0bc2cceecd';
const _proofV1 =
    '4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e';
const _responseV1 =
    '3935eafd48858c7ee2cc76c6bc2191e1839bd9d7f1973e61c107085f5df77b42';

final _t0 = DateTime.utc(2026, 12, 2, 10);

class _Clock {
  DateTime now = _t0;
  DateTime call() => now;
}

LanSecrets _both() => LanSecrets(
  current: const LanSecretEntry(version: 2, secret: _secret2),
  previous: LanSecretEntry(
    version: 1,
    secret: _secret1,
    validUntil: _t0.add(const Duration(hours: 24)),
  ),
);

LanAuth _auth(_Clock c, {LanSecrets? secrets}) => LanAuth(
  secrets:
      secrets ??
      const LanSecrets(current: LanSecretEntry(version: 1, secret: _secret1)),
  tenantId: _tenant,
  now: c.call,
  random: Random(7),
);

String _resp(
  LanAuth a,
  String nonce, {
  String studentId = _student,
  int version = 1,
  String secret = _secret1,
  String examId = _exam,
  String deviceId = _device,
}) => lanAuthResponse(
  ticketHex: lanTicket(
    secretB64url: secret,
    version: version,
    studentId: studentId,
  ),
  examId: examId,
  nonce: nonce,
  deviceId: deviceId,
);

bool _login(
  LanAuth a,
  String nonce,
  String response, {
  String studentId = _student,
  int version = 1,
  String examId = _exam,
  String deviceId = _device,
}) => a.verifyLogin(
  studentId: studentId,
  version: version,
  nonce: nonce,
  deviceId: deviceId,
  examId: examId,
  response: response,
);

void main() {
  group('LanAuth', () {
    test('the doc test vectors', () {
      final a = _auth(_Clock());
      expect(a.proof('n-123', 1), _proofV1);
      expect(
        lanTicket(secretB64url: _secret1, version: 1, studentId: _student),
        _ticketV1,
      );
      expect(
        lanAuthResponse(
          ticketHex: _ticketV1,
          examId: _exam,
          nonce: _fixedNonce,
          deviceId: _device,
        ),
        _responseV1,
      );
    });

    test('proof: current and previous (before validUntil), else null', () {
      final c = _Clock();
      final a = _auth(c, secrets: _both());
      expect(a.versions, [2, 1]);
      expect(a.proof('n-123', 1), _proofV1);
      expect(
        a.proof('n-123', 2),
        lanProof(secretB64url: _secret2, version: 2, nonce: 'n-123'),
      );
      expect(a.proof('n-123', 3), isNull);
      c.now = _t0.add(const Duration(hours: 24));
      expect(a.versions, [2]);
      expect(a.proof('n-123', 1), isNull);
    });

    test('a challenge is 22 base64url chars, 16 bytes, never repeated', () {
      final a = _auth(_Clock());
      final n1 = a.issueChallenge();
      final n2 = a.issueChallenge();
      expect(n1, matches(RegExp(r'^[A-Za-z0-9_-]{22}$')));
      expect(base64Url.decode('$n1=='), hasLength(16));
      expect(n1, isNot(n2));
    });

    test('a right response logs in', () {
      final a = _auth(_Clock());
      final n = a.issueChallenge();
      expect(_login(a, n, _resp(a, n)), isTrue);
    });

    test(
      'previous version is accepted before validUntil and rejected after',
      () {
        final c = _Clock();
        final a = _auth(c, secrets: _both());
        var n = a.issueChallenge();
        expect(_login(a, n, _resp(a, n)), isTrue);
        c.now = _t0.add(const Duration(hours: 24, seconds: -30));
        n = a.issueChallenge();
        expect(_login(a, n, _resp(a, n)), isTrue);
        c.now = _t0.add(const Duration(hours: 24));
        n = a.issueChallenge();
        expect(_login(a, n, _resp(a, n)), isFalse);
        // The current version still works.
        n = a.issueChallenge();
        expect(
          _login(a, n, _resp(a, n, version: 2, secret: _secret2), version: 2),
          isTrue,
        );
      },
    );

    test('another student ticket fails', () {
      final a = _auth(_Clock());
      final n = a.issueChallenge();
      expect(_login(a, n, _resp(a, n, studentId: _other)), isFalse);
    });

    test('a ticket of the wrong secret fails', () {
      final a = _auth(_Clock());
      final n = a.issueChallenge();
      expect(_login(a, n, _resp(a, n, secret: _secret2)), isFalse);
    });

    test('a reused nonce fails, even with a right response', () {
      final a = _auth(_Clock());
      final n = a.issueChallenge();
      expect(_login(a, n, _resp(a, n)), isTrue);
      expect(_login(a, n, _resp(a, n)), isFalse);
    });

    test('the nonce is consumed by a failed attempt too', () {
      final a = _auth(_Clock());
      final n = a.issueChallenge();
      expect(_login(a, n, 'a' * 64), isFalse);
      expect(_login(a, n, _resp(a, n)), isFalse);
    });

    test('an unknown nonce fails', () {
      final a = _auth(_Clock());
      expect(_login(a, _fixedNonce, _resp(a, _fixedNonce)), isFalse);
    });

    test('an expired nonce fails (60 s)', () {
      final c = _Clock();
      final a = _auth(c);
      var n = a.issueChallenge();
      c.now = _t0.add(const Duration(seconds: 59));
      expect(_login(a, n, _resp(a, n)), isTrue);
      c.now = _t0;
      n = a.issueChallenge();
      c.now = _t0.add(const Duration(seconds: 60));
      expect(_login(a, n, _resp(a, n)), isFalse);
    });

    test('a different deviceId or examId in the response fails', () {
      final a = _auth(_Clock());
      var n = a.issueChallenge();
      expect(_login(a, n, _resp(a, n, deviceId: 'device-other')), isFalse);
      n = a.issueChallenge();
      expect(
        _login(
          a,
          n,
          _resp(a, n, examId: '8a1f2c3d-0000-4000-8000-0000000000e2'),
        ),
        isFalse,
      );
      // The server verifies for the deviceId it is told; a replay from
      // another device does not verify either.
      n = a.issueChallenge();
      expect(_login(a, n, _resp(a, n), deviceId: 'device-other'), isFalse);
    });

    test('an unknown version or a malformed response fails', () {
      final a = _auth(_Clock());
      var n = a.issueChallenge();
      expect(_login(a, n, _resp(a, n), version: 9), isFalse);
      n = a.issueChallenge();
      expect(_login(a, n, 'not-hex'), isFalse);
      n = a.issueChallenge();
      expect(_login(a, n, ''), isFalse);
    });

    test('an uppercase-hex response is accepted', () {
      final a = _auth(_Clock());
      final n = a.issueChallenge();
      expect(_login(a, n, _resp(a, n).toUpperCase()), isTrue);
    });

    test('at most 200 outstanding nonces: the oldest is evicted', () {
      final c = _Clock();
      final a = _auth(c);
      final first = a.issueChallenge();
      final rest = [for (var i = 0; i < 199; i++) a.issueChallenge()];
      expect(a.outstanding, 200);
      // The 201st evicts the first.
      final extra = a.issueChallenge();
      expect(a.outstanding, 200);
      expect(_login(a, first, _resp(a, first)), isFalse);
      expect(_login(a, rest.first, _resp(a, rest.first)), isTrue);
      expect(_login(a, extra, _resp(a, extra)), isTrue);
    });

    test('expired nonces are dropped and do not count as outstanding', () {
      final c = _Clock();
      final a = _auth(c);
      for (var i = 0; i < 150; i++) {
        a.issueChallenge();
      }
      c.now = _t0.add(const Duration(minutes: 5));
      a.issueChallenge();
      expect(a.outstanding, 1);
    });
  });

  group('LanSecretStore', () {
    LanSecretInfo info({bool previous = false, bool blind = false}) =>
        LanSecretInfo.fromJson({
          'current': {'version': 2, if (!blind) 'secret': _secret2},
          'previous': previous
              ? {
                  'version': 1,
                  'secret': _secret1,
                  'validUntil': '2026-12-03T10:00:00.000Z',
                }
              : null,
        });

    test('saves under lan_secret_<tenant> with the server shape', () async {
      final kv = MemoryKv();
      final store = LanSecretStore(kv, _tenant);
      expect(await store.read(), isNull);
      await store.save(info(previous: true));
      expect(kv.values.keys, ['lan_secret_$_tenant']);
      expect(jsonDecode(kv.values['lan_secret_$_tenant']!), {
        'current': {'version': 2, 'secret': _secret2},
        'previous': {
          'version': 1,
          'secret': _secret1,
          'validUntil': '2026-12-03T10:00:00.000Z',
        },
      });
      final s = (await store.read())!;
      expect(s.current.version, 2);
      expect(s.previous!.validUntil, DateTime.utc(2026, 12, 3, 10));
      expect(s.versionsAt(_t0), [2, 1]);
    });

    test('a rotated-out secret stays valid for 24 h only', () async {
      final store = LanSecretStore(MemoryKv(), _tenant);
      await store.save(info(previous: true));
      final s = (await store.read())!;
      expect(s.versionsAt(DateTime.utc(2026, 12, 3, 9, 59)), [2, 1]);
      expect(s.versionsAt(DateTime.utc(2026, 12, 3, 10)), [2]);
    });

    test('a blind answer (no secret) is refused and stores nothing', () async {
      final kv = MemoryKv();
      await expectLater(
        LanSecretStore(kv, _tenant).save(info(blind: true)),
        throwsA(isA<LanSecretUnavailable>()),
      );
      expect(kv.values, isEmpty);
    });

    test('tenants do not share a secret; clear removes it', () async {
      final kv = MemoryKv();
      await LanSecretStore(kv, _tenant).save(info());
      expect(await LanSecretStore(kv, 'other-tenant').read(), isNull);
      await LanSecretStore(kv, _tenant).clear();
      expect(await LanSecretStore(kv, _tenant).read(), isNull);
    });

    test('a damaged value reads as null', () async {
      final kv = MemoryKv()..values['lan_secret_$_tenant'] = '{not json';
      expect(await LanSecretStore(kv, _tenant).read(), isNull);
    });
  });
}
