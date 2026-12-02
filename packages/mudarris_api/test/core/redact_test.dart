import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

void main() {
  test('masks bearer, family, refreshToken, codes and secrets', () {
    expect(redact('Authorization: Bearer abc.def.ghi'),
        isNot(contains('abc.def.ghi')));
    expect(redact('Authorization: Family tok_123-xyz'),
        isNot(contains('tok_123-xyz')));
    expect(redact('{"refreshToken":"r3fresh-VALUE"}'),
        isNot(contains('r3fresh-VALUE')));
    expect(redact('code ABCDEFGH2345 here'), isNot(contains('ABCDEFGH2345')));
    final secret = '${'A' * 20}b-_${'0' * 20}';
    expect(secret.length, 43);
    expect(redact('s=$secret'), isNot(contains(secret)));
    expect(redact('plain text 123'), 'plain text 123');
    expect(redact('Unauthorized request'), 'Unauthorized request');
    expect(redact('code abcdefgh2345'), isNot(contains('abcdefgh2345')));
  });
}
