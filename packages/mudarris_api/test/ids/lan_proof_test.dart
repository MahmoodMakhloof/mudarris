import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

const _secret =
    'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8'; // base64url of bytes 0..31

void main() {
  lanAuthTests();
  test('lanProof matches the API/doc vector (key = the 32 decoded bytes)', () {
    // apps/api/src/exams/lan-proof.spec.ts and docs/SYNC_PROTOCOL.md "LAN exam secret":
    //   printf 'mudarris-exam|v1|n-123' | openssl dgst -sha256 -mac HMAC \
    //     -macopt hexkey:000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f
    expect(
      lanProof(secretB64url: _secret, version: 1, nonce: 'n-123'),
      '4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e',
    );
  });

  test('lanProof depends on version and nonce', () {
    final base = lanProof(secretB64url: _secret, version: 1, nonce: 'n-123');
    expect(
      lanProof(secretB64url: _secret, version: 2, nonce: 'n-123'),
      isNot(base),
    );
    expect(
      lanProof(secretB64url: _secret, version: 1, nonce: 'n-124'),
      isNot(base),
    );
    expect(base, matches(RegExp(r'^[0-9a-f]{64}$')));
  });

  test('lanTicket matches the openssl vector', () {
    // Computed once with:
    //   printf 'mudarris-exam-login|v1|35fb7514-0876-43c2-b873-091ac91b1a3a' | openssl dgst -sha256 -mac HMAC \
    //     -macopt hexkey:000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f
    // Phase 4 Task 1 (API signLanTicket) must pin the same value.
    const expected =
        '4ed4fc2a5fe52b58230ae1fd196392ba390d72b04a4d75c30e9d9a0bc2cceecd';
    expect(
      lanTicket(
        secretB64url: _secret,
        version: 1,
        studentId: '35fb7514-0876-43c2-b873-091ac91b1a3a',
      ),
      expected,
    );
    // The student id is lowercased before signing.
    expect(
      lanTicket(
        secretB64url: _secret,
        version: 1,
        studentId: '35FB7514-0876-43C2-B873-091AC91B1A3A',
      ),
      expected,
    );
    expect(
      lanTicket(
        secretB64url: _secret,
        version: 2,
        studentId: '35fb7514-0876-43c2-b873-091ac91b1a3a',
      ),
      isNot(expected),
    );
  });

  test('padded base64url secret decodes to the same key', () {
    expect(
      lanProof(secretB64url: '$_secret=', version: 1, nonce: 'n-123'),
      '4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e',
    );
  });

  test('a secret that is not 32 bytes is rejected', () {
    expect(
      () => lanProof(secretB64url: 'AAEC', version: 1, nonce: 'x'),
      throwsFormatException,
    );
    expect(
      () => lanProof(secretB64url: 'not base64!', version: 1, nonce: 'x'),
      throwsFormatException,
    );
  });

  test('constantTimeEquals', () {
    expect(constantTimeEquals('abc', 'abc'), isTrue);
    expect(constantTimeEquals('', ''), isTrue);
    expect(constantTimeEquals('abc', 'abd'), isFalse);
    expect(constantTimeEquals('abc', 'ab'), isFalse);
    expect(constantTimeEquals('ab', 'abc'), isFalse);
    expect(constantTimeEquals('é', 'e'), isFalse);
  });
}

void lanAuthTests() {
  const ticket =
      '4ed4fc2a5fe52b58230ae1fd196392ba390d72b04a4d75c30e9d9a0bc2cceecd';
  const exam = '8a1f2c3d-0000-4000-8000-0000000000e1';
  const nonce = 'Zm9vYmFyYmF6cXV4MTIzNA';

  test(
    'lanAuthResponse matches the openssl vector (key = hex-decoded ticket)',
    () {
      // printf 'mudarris-exam-auth|8a1f2c3d-0000-4000-8000-0000000000e1|Zm9vYmFyYmF6cXV4MTIzNA|device-7f3a' \
      //   | openssl dgst -sha256 -mac HMAC -macopt hexkey:<ticket>
      expect(
        lanAuthResponse(
          ticketHex: ticket,
          examId: exam,
          nonce: nonce,
          deviceId: 'device-7f3a',
        ),
        '3935eafd48858c7ee2cc76c6bc2191e1839bd9d7f1973e61c107085f5df77b42',
      );
    },
  );

  test('lanAuthResponse binds exam, nonce and device', () {
    String r({String e = exam, String n = nonce, String d = 'device-7f3a'}) =>
        lanAuthResponse(ticketHex: ticket, examId: e, nonce: n, deviceId: d);
    final base = r();
    expect(r(e: '8a1f2c3d-0000-4000-8000-0000000000e2'), isNot(base));
    expect(r(n: 'Zm9vYmFyYmF6cXV4MTIzNB'), isNot(base));
    expect(r(d: 'device-7f3b'), isNot(base));
  });

  test('lanAuthResponse rejects a ticket that is not 64 hex chars', () {
    expect(
      () => lanAuthResponse(
        ticketHex: 'zz',
        examId: exam,
        nonce: nonce,
        deviceId: 'd',
      ),
      throwsFormatException,
    );
  });
}
