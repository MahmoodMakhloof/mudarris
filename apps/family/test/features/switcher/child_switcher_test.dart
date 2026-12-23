import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/data/recovery_notice.dart';
import 'package:mudarris_family/features/switcher/child_switcher.dart';

import '../../support/ffi_db_opener.dart';

Map<String, Object?> teacherBody(
  String tenantId,
  String name,
  String? accent,
) => {
  'tenantId': tenantId,
  'displayName': name,
  'branding': {'accentColor': accent},
};

class Boot {
  Boot(
    this.fake,
    this.router,
    this.groupId,
    this.parentEntry,
    this.studentEntry,
  );
  final FakeFamilyApi fake;
  final GoRouter router;
  final String groupId;
  final KeyEntry parentEntry;
  final KeyEntry studentEntry;
}

/// One child «عمر أحمد» with a parent entry (teacher A, blue) and a
/// student entry (teacher B, ruby).
Future<Boot> boot(WidgetTester tester, {bool studentOnly = false}) async {
  final fake = FakeFamilyApi();
  final parentCode = fake.issueCode(
    FamilyScope.parent,
    studentName: 'عمر أحمد',
    tenantId: 'tA',
    tenantName: 'أ. سامي',
    bodies: {'/family/teacher': teacherBody('tA', 'أ. سامي', 'blue')},
  );
  final studentCode = fake.issueCode(
    FamilyScope.student,
    studentName: 'عمر أحمد',
    tenantId: 'tB',
    tenantName: 'أ. هالة',
    bodies: {'/family/teacher': teacherBody('tB', 'أ. هالة', 'ruby')},
  );
  late Boot b;
  await tester.runAsync(() async {
    await configureDependencies(
      opener: FfiDbOpener(),
      secureKv: FakeSecureKv(),
      httpClient: fake.client,
      apiBaseUrl: 'https://mudarris.online/api',
      deviceName: () async => null,
    );
    final api = getIt<FamilyApi>();
    final keyring = getIt<KeyringStore>();
    final groups = getIt<ChildGroups>();
    KeyEntry? pe;
    if (!studentOnly) {
      pe = await keyring.add(await api.redeem(parentCode), parentCode);
      await groups.assign(pe);
    }
    final se = await keyring.add(await api.redeem(studentCode), studentCode);
    final gid = await groups.assign(se);
    b = Boot(fake, getIt<GoRouter>(), gid, pe ?? se, se);
  });
  return b;
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump(const Duration(milliseconds: 100));
  }
  // The teacher's colour has cross-faded in.
  await t.pump(const Duration(milliseconds: 500));
}

MdColors colorsIn(WidgetTester t) =>
    MdColors.of(t.element(find.byType(Scaffold).first));

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('parent entry is the default and shows الحسابات', (t) async {
    final b = await boot(t);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    expect(find.text(tabAccounts), findsOneWidget);
    expect(find.text(tabExamNow), findsNothing);
    expect(
      find.descendant(
        of: find.byType(MdBottomNav),
        matching: find.text(tabHome),
      ),
      findsOneWidget,
    );
    expect(colorsIn(t).accent, const Color(0xFF255FCF)); // teacher A: blue
  });

  testWidgets('a chip per teacher switches in one tap', (t) async {
    final b = await boot(t);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    expect(find.byType(MdChip), findsNWidgets(2));
    await t.tap(find.byKey(Key('teacher-chip-${b.studentEntry.entryId}')));
    await settle(t);
    expect(colorsIn(t).accent, MdAccent.pink.color);
    expect(find.text(tabAccounts), findsNothing);
  });

  testWidgets('a student entry shows no الحسابات, never asks for money, '
      'and switching entries swaps the accent', (t) async {
    final b = await boot(t);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    final before = colorsIn(t).accent;

    // Open the top sheet through the root navigator and pick teacher B.
    await t.tap(find.byKey(const Key('child-switcher-open')));
    await settle(t);
    expect(find.text('أ. هالة'), findsWidgets);
    await t.tap(find.byKey(Key('entry-chip-${b.studentEntry.entryId}')));
    await settle(t);

    expect(find.text(tabAccounts), findsNothing);
    expect(find.text(tabExamNow), findsOneWidget);
    expect(colorsIn(t).accent, isNot(before));
    expect(colorsIn(t).accent, MdAccent.pink.color);
    // The brand green never follows the teacher.
    expect(colorsIn(t).primary, mdLight.primary);
    expect(
      b.fake.requests.where((r) => r.path.startsWith('/family/money')),
      isEmpty,
    );

    // Back to the parent entry: the accent returns.
    await t.tap(find.byKey(const Key('child-switcher-open')));
    await settle(t);
    await t.tap(find.byKey(Key('entry-chip-${b.parentEntry.entryId}')));
    await settle(t);
    expect(find.text(tabAccounts), findsOneWidget);
    expect(colorsIn(t).accent, const Color(0xFF255FCF));
  });

  testWidgets('a student-only child never requests money', (t) async {
    final b = await boot(t, studentOnly: true);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    expect(find.text(tabAccounts), findsNothing);
    // The home tab really fetched with the student key, so the money check
    // below is a statement about a live request log.
    expect(b.fake.requests.where((r) => r.path == '/family/home'), isNotEmpty);
    expect(b.fake.requests.where((r) => r.path.contains('money')), isEmpty);
  });

  testWidgets('rename in the edit sheet does not set manual, under a real '
      'router shell', (t) async {
    final b = await boot(t);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    await t.tap(find.byKey(const Key('child-switcher-open')));
    await settle(t);
    await t.tap(find.byKey(Key('group-edit-${b.groupId}')));
    await settle(t);
    await t.enterText(find.byKey(const Key('group-name-field')), 'عمرو');
    await t.tap(find.byKey(const Key('group-name-save')));
    await settle(t);
    final g = (await t.runAsync(() => getIt<ChildGroups>().groups()))!;
    expect(g.single.displayName, 'عمرو');
    expect(g.single.manual, isFalse);
    expect(find.byKey(const Key('group-name-field')), findsNothing);
  });

  testWidgets('split moves an entry to its own child; merge joins them back', (
    t,
  ) async {
    final b = await boot(t);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    await t.tap(find.byKey(const Key('child-switcher-open')));
    await settle(t);
    await t.tap(find.byKey(Key('group-edit-${b.groupId}')));
    await settle(t);
    await t.tap(find.byKey(Key('split-${b.studentEntry.entryId}')));
    await settle(t);
    var g = (await t.runAsync(() => getIt<ChildGroups>().groups()))!;
    expect(g, hasLength(2));
    expect(g.where((x) => x.manual), hasLength(1));

    // The top sheet stays open under the edit sheet. Merge the split child
    // back into the first one.
    await t.tap(find.byKey(Key('group-edit-${b.groupId}')));
    await settle(t);
    final other = g.firstWhere((x) => x.groupId != b.groupId).groupId;
    await t.tap(find.byKey(Key('merge-$other')));
    await settle(t);
    g = (await t.runAsync(() => getIt<ChildGroups>().groups()))!;
    expect(g, hasLength(1));
    expect(g.single.entries, hasLength(2));
  });

  testWidgets('recovery notice shows once in the switcher and is dismissible', (
    t,
  ) async {
    final b = await boot(t);
    final notice = getIt<RecoveryNotice>();
    notice.visible.value = true;
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    expect(find.text(rescanCodesNotice), findsOneWidget);
    await t.tap(find.byKey(const Key('recovery-dismiss')));
    await t.pump();
    expect(find.text(rescanCodesNotice), findsNothing);
    expect(notice.visible.value, isFalse);
  });

  testWidgets('the switcher widget renders the notice on its own', (t) async {
    final notice = ValueNotifier<bool>(true);
    await t.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: Scaffold(
          body: RecoveryNoticeBanner(
            visible: notice,
            onDismiss: () => notice.value = false,
          ),
        ),
      ),
    );
    expect(find.text(rescanCodesNotice), findsOneWidget);
  });
}
