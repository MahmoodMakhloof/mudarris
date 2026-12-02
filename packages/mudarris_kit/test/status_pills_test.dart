import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

void main() {
  test('invoiceTone follows the brief table', () {
    const table = {
      'paid': MdPillTone.ok,
      'partial': MdPillTone.gold,
      'pending': MdPillTone.neutral,
      'overdue': MdPillTone.warn,
      'cancelled': MdPillTone.neutral,
      '': MdPillTone.neutral,
      'something-new': MdPillTone.neutral,
    };
    table.forEach((status, tone) {
      expect(invoiceTone(status), tone, reason: status);
    });
  });

  test('attendanceTone: present ok, late gold, absent warn', () {
    expect(attendanceTone('present'), MdPillTone.ok);
    expect(attendanceTone('late'), MdPillTone.gold);
    expect(attendanceTone('absent'), MdPillTone.warn);
    expect(attendanceTone('excused'), MdPillTone.neutral);
  });
}
