import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

void main() {
  test('ymd and ym', () {
    expect(ymd(DateTime(2026, 1, 5)), '2026-01-05');
    expect(ym(DateTime(2026, 12, 1)), '2026-12');
  });

  test('clientTs', () {
    expect(clientTs(DateTime(2026, 12, 1, 9, 30)),
        matches(r'^2026-12-01T09:30:00[+-]\d\d:\d\d$'));
    expect(clientTs(DateTime.utc(2026, 12, 1, 9, 30)), '2026-12-01T09:30:00+00:00');
  });
}
