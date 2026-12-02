import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

void main() {
  test('tryParseInput', () {
    expect(Money.tryParseInput('٢٥٠٫٥٠')!.toWire(), '250.50');
    expect(Money.tryParseInput('1,250')!.toWire(), '1250.00');
    expect(Money.tryParseInput(' 7.5 ')!.toWire(), '7.50');
    expect(Money.tryParseInput('12.345'), isNull);
    expect(Money.tryParseInput(''), isNull);
    expect(Money.tryParseInput('abc'), isNull);
    expect(Money.tryParseInput('12345678901'), isNull);
    expect(Money.tryParseInput('1.5e3'), isNull);
  });

  test('parse wire', () {
    expect(Money.parse('250').toWire(), '250.00');
    expect(Money.parse('250.5').piastres, 25050);
    expect(Money.parse('-10.50').piastres, -1050);
    expect(Money.parse('-10.50').isNegative, isTrue);
    expect(Money.parse('0.05').piastres, 5);
    expect(() => Money.parse('1.5e3'), throwsFormatException);
    expect(() => Money.parse('1.234'), throwsFormatException);
    expect(() => Money.parse(''), throwsFormatException);
    expect(() => Money.parse('12345678901'), throwsFormatException);
  });

  test('toWire negative sub-pound and arithmetic', () {
    expect(const Money(-5).toWire(), '-0.05');
    expect((Money.parse('0.10') + Money.parse('0.20')).toWire(), '0.30');
    expect((Money.parse('1') - Money.parse('2.5')).toWire(), '-1.50');
    expect(Money.parse('1250').display(), '1,250');
    expect(Money.parse('1250.5').display(), '1,250.50');
    expect(Money.parse('3') == Money.parse('3.00'), isTrue);
    expect(Money.parse('3').hashCode, Money.parse('3.00').hashCode);
  });
}
