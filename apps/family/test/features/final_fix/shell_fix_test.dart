import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/code_entry/code_entry_page.dart';
import 'package:mudarris_family/features/lan_exam/lan_connect_page.dart';

import '../switcher/child_switcher_test.dart' show boot, settle;

const expiredNotice =
    'انتهت صلاحية هذا الكود. اطلب من المدرس كودًا جديدًا أو امسح الكارت مرة أخرى.';

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  testWidgets('B-C1: the student exam-now tab reaches the LAN connect page', (
    t,
  ) async {
    final b = await boot(t, studentOnly: true);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    expect(find.text(AppLocalizationsHack.comingSoon), findsNothing);
    await t.tap(find.text(tabExamNow));
    await settle(t);
    // The tab body is real (no "coming soon") and offers the way in.
    expect(find.text(AppLocalizationsHack.comingSoon), findsNothing);
    await t.tap(find.byKey(const Key('exam-now-open')));
    await settle(t);
    expect(find.byType(LanConnectPage), findsOneWidget);
  });

  testWidgets('B-C1: a parent entry has no exam-now tab', (t) async {
    final b = await boot(t);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    expect(find.text(tabExamNow), findsNothing);
    expect(find.byKey(const Key('exam-now-open')), findsNothing);
  });

  testWidgets('B-I1: a 401 shows the expiry notice and a scan-again action', (
    t,
  ) async {
    final b = await boot(t, studentOnly: true);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.fake.force('/family/home', 401);
    b.router.go('/child/${b.groupId}');
    await settle(t);
    expect(find.text(expiredNotice), findsOneWidget);
    // The child's name says which code it was.
    expect(find.textContaining('عمر أحمد'), findsWidgets);
    expect(
      await t.runAsync(() => getIt<KeyringStore>().entries()),
      isEmpty,
      reason: 'the dead key is gone, but not silently',
    );
    await t.tap(find.byKey(const Key('expired-scan-again')));
    await settle(t);
    expect(find.byType(CodeEntryPage), findsOneWidget);
  });

  testWidgets('B-I1: the notice can be dismissed', (t) async {
    final b = await boot(t, studentOnly: true);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.fake.force('/family/home', 401);
    b.router.go('/child/${b.groupId}');
    await settle(t);
    await t.tap(find.byKey(const Key('expired-dismiss')));
    await settle(t);
    expect(find.text(expiredNotice), findsNothing);
  });

  testWidgets('minor: the entry chip is at least 48 dp high', (t) async {
    final b = await boot(t);
    await t.pumpWidget(FamilyApp(router: b.router));
    b.router.go('/child/${b.groupId}');
    await settle(t);
    await t.tap(find.byKey(const Key('child-switcher-open')));
    await settle(t);
    final h = t.getSize(find.byKey(Key('entry-chip-${b.parentEntry.entryId}')));
    expect(h.height, greaterThanOrEqualTo(48));
  });
}

/// The ARB string for the placeholder this wave removes.
class AppLocalizationsHack {
  static const comingSoon = 'قريبًا';
}
