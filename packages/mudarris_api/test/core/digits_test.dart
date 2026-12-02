import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

void main() {
  test('normalizeDigits maps Arabic-Indic, Persian digits and separators', () {
    expect(normalizeDigits('٢٥٠٫٥٠'), '250.50');
    expect(normalizeDigits('۱۲۳'), '123');
    expect(normalizeDigits('١٬٢٥٠'), '1,250');
    expect(normalizeDigits('١٢،٥'), '12,5');
    expect(normalizeDigits('abc 12'), 'abc 12');
  });
}
