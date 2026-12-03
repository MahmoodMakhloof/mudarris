import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../../support/ffi_db_opener.dart';

void main() {
  tearDown(() async => resetDependencies());

  test('opening the app refreshes the LAN credentials of every key', () async {
    final dir = Directory.systemTemp.createTempSync('lan-open');
    addTearDown(() => dir.deleteSync(recursive: true));
    final kv = FakeSecureKv();
    final fake = FakeFamilyApi();
    Future<void> boot() => configureDependencies(
      opener: FfiDbOpener(directory: dir.path),
      secureKv: kv,
      httpClient: fake.client,
      apiBaseUrl: 'https://mudarris.online/api',
      deviceName: () async => null,
    );

    await boot();
    final code = fake.issueCode(FamilyScope.student, tenantId: 'tA');
    await getIt<KeyringStore>().add(
      await getIt<FamilyApi>().redeem(code),
      code,
    );
    expect(fake.requests.where((r) => r.path.contains('exam-lan')), isEmpty);
    await resetDependencies();

    await boot(); // the app opens again with the key already stored
    for (var i = 0; i < 50; i++) {
      if (fake.requests.any((r) => r.path.contains('exam-lan'))) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(
      fake.requests.where((r) => r.path.contains('exam-lan')),
      hasLength(1),
    );
  });
}
