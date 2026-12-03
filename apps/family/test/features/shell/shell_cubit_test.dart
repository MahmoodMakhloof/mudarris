import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/shell/shell_cubit.dart';

import '../../support/ffi_db_opener.dart';

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  test('tabs: money exists only in parent mode', () {
    expect(tabsFor(FamilyScope.parent), contains(ShellTab.accounts));
    expect(tabsFor(FamilyScope.student), isNot(contains(ShellTab.accounts)));
    expect(tabsFor(FamilyScope.unknown), isNot(contains(ShellTab.accounts)));
  });

  test('recheckScope follows /family/me once, keeping the key', () async {
    final fake = FakeFamilyApi();
    final code = fake.issueCode(
      FamilyScope.student,
      studentName: 'سلمى',
      tenantId: 'tX',
      bodies: {
        '/family/me': {
          'scope': 'parent',
          'student': {'id': 's', 'name': 'سلمى'},
          'tenant': {'id': 'tX', 'displayName': 'م'},
        },
      },
    );
    await configureDependencies(
      opener: FfiDbOpener(),
      secureKv: FakeSecureKv(),
      httpClient: fake.client,
      apiBaseUrl: 'https://mudarris.online/api',
      deviceName: () async => null,
    );
    final entry = await getIt<KeyringStore>().add(
      await getIt<FamilyApi>().redeem(code),
      code,
    );
    await getIt<ChildGroups>().assign(entry);
    final cubit = getIt<ShellCubit>();
    await cubit.load();
    expect(cubit.state.mode, FamilyScope.student);
    expect(await cubit.recheckScope(entry.entryId), isTrue);
    expect(cubit.state.mode, FamilyScope.parent);
    expect(await cubit.recheckScope(entry.entryId), isFalse);
    expect(await getIt<KeyringStore>().byId(entry.entryId), isNotNull);
    await cubit.close();
  });
}
