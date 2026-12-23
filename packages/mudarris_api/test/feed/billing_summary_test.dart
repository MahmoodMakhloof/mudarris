import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

import '../support/doc_json.dart';

void main() {
  Map<String, dynamic> fx() =>
      (fixture('feed/tenant_billing_summary.json') as Map).cast();

  test('fromJson decodes every field; null maxStudents is unlimited', () {
    final s = BillingSummary.fromJson(fx());
    expect(s.planCode, 'pro');
    expect(s.planName, 'محترف');
    expect(s.status, SubStatus.pastDue);
    expect(s.trialEndsAt, isNull);
    expect(s.currentPeriodEnd, DateTime.utc(2026, 12, 10, 21));
    expect(s.pastDueSince, DateTime.utc(2026, 12, 11, 5));
    expect(s.cancelAtPeriodEnd, isFalse);
    expect(s.maxStudents, isNull);
    expect(s.maxAssistants, 5);
  });

  test('a row kept from before names were sent shows its code', () {
    expect(BillingSummary.fromJson(fx()..remove('planName')).planName, 'pro');
  });

  test('an unknown status decodes to unknown, never throws', () {
    final s = BillingSummary.fromJson({...fx(), 'status': 'paused'});
    expect(s.status, SubStatus.unknown);
  });

  test('raw round-trips untouched and the registry decodes the entity', () {
    final data = fx();
    final row = decodeFeedRow('tenant_billing_summary', data);
    expect(row, isA<BillingSummary>());
    expect(row!.raw, same(data));
    expect(kFeedEntities, contains('tenant_billing_summary'));
  });
}
