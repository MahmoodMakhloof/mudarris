import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../../support/ffi_db_opener.dart';
import '../home/home_fixtures.dart';

class MonthHarness {
  MonthHarness(this.fake, this.router, this.groupId, this.entry);
  final FakeFamilyApi fake;
  final GoRouter router;
  final String groupId;
  final KeyEntry entry;

  Iterable<String> paths(String prefix) =>
      fake.requests.map((r) => r.path).where((p) => p.startsWith(prefix));
}

/// A month body for `/family/attendance` or `/family/homework`.
Map<String, Object?> monthJson({
  String today = '2026-12-10',
  String? month,
  Map<String, int> counts = const {},
  List<Map<String, Object?>> days = const [],
}) => {
  'month': month ?? today.substring(0, 7),
  'today': today,
  'counts': counts,
  'days': days,
};

/// One child with one key. [bodies] answer by path (a query string is part of
/// the path); [storedScope] is what the device believes after a re-issue.
Future<MonthHarness> bootMonth(
  WidgetTester t, {
  required FamilyScope serverScope,
  FamilyScope? storedScope,
  Map<String, Object?> bodies = const {},
  String studentName = 'عمر أحمد',
  String tenantName = 'أ. سامي',
}) async {
  final fake = FakeFamilyApi();
  final code = fake.issueCode(
    serverScope,
    studentName: studentName,
    tenantId: 'tA',
    tenantName: tenantName,
    bodies: {
      '/family/teacher': teacherJson(),
      '/family/home': serverScope == FamilyScope.parent
          ? parentHomeJson()
          : studentHomeJson(),
      ...bodies,
    },
  );
  late MonthHarness h;
  await t.runAsync(() async {
    await configureDependencies(
      opener: FfiDbOpener(),
      secureKv: FakeSecureKv(),
      httpClient: fake.client,
      apiBaseUrl: 'https://mudarris.online/api',
      deviceName: () async => null,
    );
    var e = await getIt<KeyringStore>().add(
      await getIt<FamilyApi>().redeem(code),
      code,
    );
    if (storedScope != null && storedScope != serverScope) {
      await getIt<Database>().update(
        'keys',
        {'scope': storedScope.wire},
        where: 'entry_id = ?',
        whereArgs: [e.entryId],
      );
      e = (await getIt<KeyringStore>().byId(e.entryId))!;
    }
    final gid = await getIt<ChildGroups>().assign(e);
    h = MonthHarness(fake, getIt<GoRouter>(), gid, e);
  });
  return h;
}

Future<void> settleMonth(WidgetTester t) async {
  for (var i = 0; i < 25; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> openTab(WidgetTester t, MonthHarness h, String tabLabel) async {
  await t.pumpWidget(FamilyApp(router: h.router));
  h.router.go('/child/${h.groupId}');
  await settleMonth(t);
  await t.tap(find.text(tabLabel));
  await settleMonth(t);
}
