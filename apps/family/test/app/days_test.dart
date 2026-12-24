import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/features/onboarding/welcome_page.dart';
import 'package:mudarris_family/features/shell/child_shell.dart';

import '../support/ffi_db_opener.dart';

/// A family over several days on one phone: the app is closed and opened again, and codes are added from inside it. Every other
/// test starts on the page it is about, so only this one sees which page the app opens on.
void main() {
  late Directory dir;
  late FakeSecureKv kv;
  late FakeFamilyApi fake;

  setUp(() async {
    await resetDependencies();
    dir = await Directory.systemTemp.createTemp('family');
    kv = FakeSecureKv();
    fake = FakeFamilyApi();
  });
  tearDown(() async {
    await resetDependencies();
    await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<GoRouter> open(WidgetTester t) async {
    await t.runAsync(() async {
      await resetDependencies();
      await configureDependencies(
        opener: FfiDbOpener(directory: dir.path),
        secureKv: kv,
        httpClient: fake.client,
        apiBaseUrl: 'https://mudarris.online/api',
        deviceName: () async => null,
      );
    });
    final router = getIt<GoRouter>();
    // A new key: a new start of the app, nothing kept from the last one.
    await t.pumpWidget(FamilyApp(key: UniqueKey(), router: router));
    await settle(t);
    return router;
  }

  Future<void> add(WidgetTester t, GoRouter router, String code) async {
    router.push('/add-code');
    await settle(t);
    await t.enterText(find.byType(TextField), code);
    await t.pump();
    await t.tap(find.text('تأكيد'));
    await settle(t);
    await settle(t);
    // «تمت إضافة…» leaves by itself.
    await t.pump(const Duration(seconds: 5));
    await settle(t);
  }

  String name(WidgetTester t) => t
      .widgetList<Text>(
        find.descendant(
          of: find.byKey(const Key('child-switcher-open')),
          matching: find.byType(Text),
        ),
      )
      .first
      .data!;

  testWidgets('the app opens on the child, not on «add a code» again', (
    t,
  ) async {
    final omar = fake.issueCode(
      FamilyScope.parent,
      studentId: 's1',
      studentName: 'عمر أحمد',
      tenantId: 'tA',
      tenantName: 'أ. سامي',
    );
    var router = await open(t);
    expect(find.byType(WelcomePage), findsOneWidget);
    await add(t, router, omar);
    expect(find.byType(ChildShell), findsOneWidget);
    expect(name(t), 'عمر أحمد');

    router = await open(t);
    expect(find.byType(WelcomePage), findsNothing);
    expect(name(t), 'عمر أحمد');

    // A brother: his page opens at once, and is the one the app opens on from now on.
    final ali = fake.issueCode(
      FamilyScope.parent,
      studentId: 's2',
      studentName: 'علي محمود',
      tenantId: 'tA',
      tenantName: 'أ. سامي',
    );
    await add(t, router, ali);
    expect(name(t), 'علي محمود');
    await t.tap(find.byKey(const Key('child-switcher-open')));
    await settle(t);
    expect(find.text('عمر أحمد'), findsOneWidget);
    await t.tapAt(const Offset(10, 590));
    await settle(t);
    await open(t);
    expect(name(t), 'علي محمود');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'the student\'s own code beside the parent\'s shows at once, and is told apart',
    (t) async {
      String code(FamilyScope s) => fake.issueCode(
        s,
        studentId: 's1',
        studentName: 'عمر أحمد',
        tenantId: 'tA',
        tenantName: 'أ. سامي',
      );
      final router = await open(t);
      await add(t, router, code(FamilyScope.parent));
      expect(find.text(tabAccounts), findsOneWidget);
      await add(t, router, code(FamilyScope.student));
      expect(find.text(modeParentLabel), findsOneWidget);
      expect(find.text(modeStudentLabel), findsOneWidget);
      // It opens on the code just added: a student has no money tab.
      expect(find.text(tabAccounts), findsNothing);
      await t.tap(find.text(modeParentLabel));
      await settle(t);
      expect(find.text(tabAccounts), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    },
  );
}
