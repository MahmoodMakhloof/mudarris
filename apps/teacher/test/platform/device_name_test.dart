import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/platform/device_name.dart';

void main() {
  test('"<manufacturer> <model>", trimmed', () {
    expect(formatDeviceName(' samsung ', 'SM-A515F '), 'samsung SM-A515F');
    expect(formatDeviceName('', 'Pixel 8'), 'Pixel 8');
    expect(formatDeviceName(' ', ''), isNull);
    expect(formatDeviceName('x' * 80, 'y' * 80), hasLength(100));
  });
}
