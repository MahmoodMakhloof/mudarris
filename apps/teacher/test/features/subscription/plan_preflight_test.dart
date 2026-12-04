import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/subscription/plan_preflight.dart';

import '../../support/fake_billing.dart';

void main() {
  late FakeBillingAccess billing;
  setUp(() => billing = FakeBillingAccess());

  test('allowed under the limit', () async {
    expect(await planPreflight(billing, 'student'), isNull);
  });

  test('student at the limit is refused with limit/used', () async {
    billing.info = subscriptionJson(students: 120, maxStudents: 120);
    final r = await planPreflight(billing, 'student');
    expect(r!.suspended, isFalse);
    expect([r.resource, r.limit, r.used], ['student', 120, 120]);
  });

  test('a group is not limited by count, only by suspension', () async {
    billing.info = subscriptionJson(students: 120, maxStudents: 120);
    expect(await planPreflight(billing, 'group'), isNull);
    billing.info = subscriptionJson(status: 'suspended');
    expect((await planPreflight(billing, 'group'))!.suspended, isTrue);
    expect((await planPreflight(billing, 'student'))!.suspended, isTrue);
  });

  test('cancelled is refused like suspended', () async {
    billing.info = subscriptionJson(status: 'cancelled');
    expect((await planPreflight(billing, 'student'))!.suspended, isTrue);
  });

  test('offline (or no billing access) queues: never refuses', () async {
    billing.subscriptionError = NetworkException('down');
    expect(await planPreflight(billing, 'student'), isNull);
    expect(await planPreflight(null, 'student'), isNull);
  });
}
