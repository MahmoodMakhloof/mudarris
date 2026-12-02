import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

void main() {
  test('Marks parse and toWire', () {
    expect(Marks.parse('7.5').hundredths, 750);
    expect(Marks.parse('7.5').toWire(), '7.50');
    expect(Marks.parse('10').toWire(), '10.00');
    expect(Marks.parse('0.25').hundredths, 25);
    expect(() => Marks.parse('7.555'), throwsFormatException);
    expect(() => Marks.parse('x'), throwsFormatException);
    expect(Marks.parse('1') == Marks.parse('1.00'), isTrue);
  });

  test('Marks match the API: non-negative, at most 9999.99', () {
    expect(Marks.parse('9999.99').hundredths, 999999);
    expect(() => Marks.parse('-1'), throwsFormatException);
    expect(() => Marks.parse('10000'), throwsFormatException);
    expect(() => Marks.parse('12345.5'), throwsFormatException);
  });
}
