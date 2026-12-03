import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/platform/exam_guard.dart';

import '../features/lan_exam/kiosk_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('dispose clears the channel handler', () async {
    final ch = GuardChannel();
    addTearDown(ch.dispose);
    final g = ExamGuard();
    var focus = 0;
    g.onFocus = (_) => focus++;
    await ch.platformCall('focus', true);
    expect(focus, 1);
    g.dispose();
    await ch.platformCall('focus', true);
    expect(focus, 1);
  });
}
