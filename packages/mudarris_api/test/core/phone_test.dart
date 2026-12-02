import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

void main() {
  test('canonicalPhone', () {
    expect(canonicalPhone('٠١٠ ١٢٣٤ ٥٦٧٨'), '01012345678');
    expect(canonicalPhone('+20 10 1234 5678'), '01012345678');
    expect(canonicalPhone('0020-1012345678'), '01012345678');
    expect(canonicalPhone('201012345678'), '01012345678');
    expect(canonicalPhone('1012345678'), '01012345678');
    expect(canonicalPhone('01012345678'), '01012345678');
    expect(canonicalPhone('(010) 1234-5678'), '01012345678');
    expect(canonicalPhone(null), isNull);
    expect(canonicalPhone(''), isNull);
    expect(canonicalPhone('   '), isNull);
    expect(canonicalPhone('0131234567'), isNull);
    expect(canonicalPhone('0101234567'), isNull);
    expect(canonicalPhone('abc'), isNull);
    expect(canonicalPhone('+1012345678'), isNull);
    expect(canonicalPhone('+0101234 5678'), isNull);
    expect(canonicalPhone('010/1234/5678'), isNull);
    expect(canonicalPhone('010_12345678'), isNull);
    expect(canonicalPhone('010.1234.5678'), '01012345678');
  });

  test('isValidPhoneInput', () {
    expect(isValidPhoneInput('٠١٠١٢٣٤٥٦٧٨'), isTrue);
    expect(isValidPhoneInput('123'), isFalse);
    expect(isValidPhoneInput(''), isFalse);
  });
}
