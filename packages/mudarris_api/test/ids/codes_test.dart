import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

/// Mirrors apps/api/src/access-codes/codes.ts (`normalizeCode`, `formatCode`, `generateCardCode`)
/// and the card-code rule in src/students/student.commands.ts (`/^[0-9A-HJKMNP-TV-Z]{8}$/`).
void main() {
  group('normalizeAccessCode', () {
    test('brief vectors', () {
      expect(normalizeAccessCode('k7m2-qx9p-abcd'), 'K7M2QX9PABCD');
      expect(normalizeAccessCode('K7M2-QX9P-ABC'), isNull);
    });

    test('strips dashes and whitespace, maps I/L to 1 and O to 0', () {
      expect(normalizeAccessCode(' k7m2 qx9p\tabcd\n'), 'K7M2QX9PABCD');
      expect(
        normalizeAccessCode('iLoo-0000-0000'),
        '11000000'
        '0000',
      );
      expect(normalizeAccessCode('K7M2--QX9P--ABCD'), 'K7M2QX9PABCD');
    });

    test('rejects U, other symbols and wrong lengths', () {
      expect(normalizeAccessCode('K7M2-QX9P-ABCU'), isNull);
      expect(normalizeAccessCode('K7M2-QX9P-AB_D'), isNull);
      expect(normalizeAccessCode('K7M2-QX9P-ABCDE'), isNull);
      expect(normalizeAccessCode(''), isNull);
      expect(normalizeAccessCode('K7M2.QX9P.ABCD'), isNull);
    });
  });

  test('formatAccessCode', () {
    expect(formatAccessCode('K7M2QX9PABCD'), 'K7M2-QX9P-ABCD');
    expect(
      () => formatAccessCode('k7m2qx9pabcd'),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => formatAccessCode('K7M2-QX9P-ABCD'),
      throwsA(isA<AssertionError>()),
    );
  });

  group('accessCodeFromQr', () {
    test('brief vector', () {
      expect(
        accessCodeFromQr('https://mudarris.online/k/K7M2-QX9P-ABCD?x=1'),
        'K7M2QX9PABCD',
      );
    });

    test(
      'url with or without dashes, any case, trailing slash, query or fragment',
      () {
        for (final p in [
          'https://mudarris.online/k/K7M2-QX9P-ABCD',
          'https://mudarris.online/k/k7m2qx9pabcd',
          'HTTPS://MUDARRIS.ONLINE/K/K7M2-QX9P-ABCD/',
          'https://mudarris.online/k/K7M2-QX9P-ABCD/?a=b',
          'https://mudarris.online/k/K7M2QX9PABCD#top',
          '  https://mudarris.online/k/K7M2-QX9P-ABCD  ',
        ]) {
          expect(accessCodeFromQr(p), 'K7M2QX9PABCD', reason: p);
        }
      },
    );

    test('bare formatted and raw codes', () {
      expect(accessCodeFromQr('K7M2-QX9P-ABCD'), 'K7M2QX9PABCD');
      expect(accessCodeFromQr('k7m2qx9pabcd'), 'K7M2QX9PABCD');
    });

    test('rejects other hosts, paths and invalid codes', () {
      expect(accessCodeFromQr('https://evil.example/k/K7M2-QX9P-ABCD'), isNull);
      expect(
        accessCodeFromQr('https://mudarris.online/x/K7M2-QX9P-ABCD'),
        isNull,
      );
      expect(
        accessCodeFromQr('https://mudarris.online/k/K7M2-QX9P-ABC'),
        isNull,
      );
      expect(accessCodeFromQr('https://mudarris.online/k/'), isNull);
      expect(accessCodeFromQr('hello'), isNull);
      expect(accessCodeFromQr('https://mudarris.online/k/%ZZ'), isNull);
      expect(accessCodeFromQr('https://mudarris.online/k/%'), isNull);
      expect(accessCodeFromQr('https://mudarris.online/k/%FF'), isNull);
      expect(accessCodeFromQr('https://mudarris.online/k/%C3'), isNull);
      expect(accessCodeFromQr('https://mudarris.online/k/%E0%A4'), isNull);
      expect(accessCodeFromQr(''), isNull);
    });
  });

  test('accessCodeQrPayload', () {
    expect(
      accessCodeQrPayload('K7M2QX9PABCD'),
      'https://mudarris.online/k/K7M2-QX9P-ABCD',
    );
    expect(
      accessCodeFromQr(accessCodeQrPayload('K7M2QX9PABCD')),
      'K7M2QX9PABCD',
    );
  });

  group('card codes', () {
    test('newCardCode is always a valid card code', () {
      for (var i = 0; i < 1000; i++) {
        final c = newCardCode();
        expect(isCardCode(c), isTrue, reason: c);
        expect(c, matches(RegExp(r'^[0-9A-HJKMNP-TV-Z]{8}$')));
      }
    });

    test('newCardCode uses the whole alphabet over many draws', () {
      final seen = <String>{};
      for (var i = 0; i < 1000; i++) {
        seen.addAll(newCardCode().split(''));
      }
      expect(seen, crockfordAlphabet.split('').toSet());
    });

    test('isCardCode', () {
      expect(isCardCode('K7M2QX9P'), isTrue);
      expect(isCardCode('k7m2qx9p'), isFalse);
      expect(isCardCode('K7M2QX9I'), isFalse);
      expect(isCardCode('K7M2QX9U'), isFalse);
      expect(isCardCode('K7M2QX9'), isFalse);
      expect(isCardCode('K7M2QX9PA'), isFalse);
      expect(isCardCode('K7M2-QX9'), isFalse);
    });
  });
}
