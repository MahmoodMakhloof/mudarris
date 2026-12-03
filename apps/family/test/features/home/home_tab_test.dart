import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/home/home_tab.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

import '../../support/ffi_db_opener.dart';
import 'home_fixtures.dart';

class Harness {
  Harness(this.fake, this.router, this.groupId, this.entry);
  final FakeFamilyApi fake;
  final GoRouter router;
  final String groupId;
  final KeyEntry entry;
}

/// One child with one key. [serverScope] is what the server really issued;
/// [storedScope] is what the device believes (they differ after a re-issue).
Future<Harness> boot(
  WidgetTester t, {
  required FamilyScope serverScope,
  FamilyScope? storedScope,
  Object? home,
}) async {
  final fake = FakeFamilyApi();
  final code = fake.issueCode(
    serverScope,
    studentName: 'عمر أحمد',
    tenantId: 'tA',
    tenantName: 'أ. سامي',
    bodies: {
      '/family/teacher': teacherJson(),
      '/family/home':
          home ??
          (serverScope == FamilyScope.parent
              ? parentHomeJson()
              : studentHomeJson()),
    },
  );
  late Harness h;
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
    h = Harness(fake, getIt<GoRouter>(), gid, e);
  });
  return h;
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 25; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> open(WidgetTester t, Harness h) async {
  await t.pumpWidget(FamilyApp(router: h.router));
  h.router.go('/child/${h.groupId}');
  await settle(t);
}

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('parent key: home tab shows the money card', (t) async {
    final h = await boot(t, serverScope: FamilyScope.parent);
    await open(t, h);
    expect(find.byType(HomeTab), findsOneWidget);
    expect(find.text('أولى ثانوي - سبت'), findsOneWidget);
    expect(find.byType(AmountText), findsWidgets);
    expect(find.text(invoicePartial), findsOneWidget);
    final homeReq = h.fake.requests.where((r) => r.path == '/family/home');
    expect(homeReq, isNotEmpty);
  });

  testWidgets('student key: home is fetched, shows the pill, never asks for '
      'money and renders no money', (t) async {
    final h = await boot(t, serverScope: FamilyScope.student);
    await open(t, h);
    // The home tab really fetched (so the money assertion below is not vacuous).
    expect(
      h.fake.requests.where(
        (r) => r.path == '/family/home' && r.authToken != null,
      ),
      isNotEmpty,
    );
    expect(find.text('مطلوب سداد'), findsOneWidget);
    expect(find.byType(AmountText), findsNothing);
    expect(h.fake.requests.where((r) => r.path.contains('money')), isEmpty);
    // Visit every tab the student has: still no money request.
    for (final label in [tabAttendance, tabHomework, tabExams, tabExamNow]) {
      await t.tap(find.text(label));
      await settle(t);
    }
    expect(h.fake.requests.where((r) => r.path.contains('money')), isEmpty);
  });

  testWidgets('P4-15d: a student body for a key stored as parent rechecks '
      'scope once, keeps the key and renders the student home', (t) async {
    final h = await boot(
      t,
      serverScope: FamilyScope.student,
      storedScope: FamilyScope.parent,
    );
    await open(t, h);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    final e = (await t.runAsync(
      () => getIt<KeyringStore>().byId(h.entry.entryId),
    ))!;
    expect(e.scope, FamilyScope.student);
    expect(find.text('مطلوب سداد'), findsOneWidget);
    expect(find.byType(AmountText), findsNothing);
    expect(find.text(tabAccounts), findsNothing);
    // The key survived and nothing was dropped.
    final keys = (await t.runAsync(() => getIt<KeyringStore>().entries()))!;
    expect(keys, hasLength(1));
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().token(h.entry.entryId))),
      isNotNull,
    );
  });

  testWidgets('P4-15d: a parent body for a key stored as student rechecks '
      'scope once and renders the parent home', (t) async {
    final h = await boot(
      t,
      serverScope: FamilyScope.parent,
      storedScope: FamilyScope.student,
    );
    await open(t, h);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    final e = (await t.runAsync(
      () => getIt<KeyringStore>().byId(h.entry.entryId),
    ))!;
    expect(e.scope, FamilyScope.parent);
    expect(find.byType(AmountText), findsWidgets);
    expect(find.text(tabAccounts), findsOneWidget);
  });

  testWidgets('a body that is broken in both scopes does not loop', (t) async {
    final h = await boot(
      t,
      serverScope: FamilyScope.parent,
      home: {'garbage': true},
    );
    await open(t, h);
    expect(h.fake.requests.where((r) => r.path == '/family/me'), hasLength(1));
    // Error state with a retry, key kept.
    expect(find.text(homeLoadFailed), findsOneWidget);
    expect(
      (await t.runAsync(() => getIt<KeyringStore>().entries()))!,
      hasLength(1),
    );
  });
}
