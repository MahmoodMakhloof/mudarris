import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/features/code_entry/code_entry_page.dart';
import 'package:mudarris_family/features/code_entry/redeem_cubit.dart';

import '../support/ffi_db_opener.dart';

void main() {
  setUp(() async {
    await resetDependencies();
  });
  tearDown(() async {
    await resetDependencies();
  });

  testWidgets('/add-code builds the real page with DI and redeems end to end', (
    tester,
  ) async {
    final fake = FakeFamilyApi();
    final code = fake.issueCode(FamilyScope.parent, studentName: 'عمر أحمد');
    await tester.runAsync(
      () => configureDependencies(
        opener: FfiDbOpener(),
        secureKv: FakeSecureKv(),
        httpClient: fake.client,
        apiBaseUrl: 'https://mudarris.online/api',
        deviceName: () async => null,
      ),
    );
    final router = getIt<GoRouter>();
    await tester.pumpWidget(FamilyApp(router: router));
    router.go('/add-code');
    await _settle(tester);
    expect(find.byType(CodeEntryPage), findsOneWidget);
    expect(getIt<RedeemCubit>(), isA<RedeemCubit>());
    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
    await tester.tap(find.byType(MdButton).first);
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await _settle(tester);
      if (router.routeInformationProvider.value.uri.path.startsWith(
        '/child/',
      )) {
        break;
      }
    }
    expect(
      fake.requests.where((r) => r.path == '/family/redeem'),
      hasLength(1),
    );
    expect(
      router.routeInformationProvider.value.uri.path,
      startsWith('/child/'),
    );
  });

  testWidgets('every Phase 4 route resolves and the app is RTL Arabic', (
    tester,
  ) async {
    await tester.runAsync(
      () => configureDependencies(
        opener: FfiDbOpener(),
        secureKv: FakeSecureKv(),
        httpClient: FakeFamilyApi().client,
        apiBaseUrl: 'https://mudarris.online/api',
        deviceName: () async => null,
      ),
    );
    final router = getIt<GoRouter>();
    await tester.pumpWidget(FamilyApp(router: router));
    await _settle(tester);
    final ctx = tester.element(find.byType(Scaffold).first);
    expect(Directionality.of(ctx), TextDirection.rtl);
    expect(Localizations.localeOf(ctx).languageCode, 'ar');

    for (final path in [
      '/welcome',
      '/add-code',
      '/child/g1',
      '/child/g1/exam/e1',
      '/notifications',
      '/settings',
      '/lan',
    ]) {
      router.go(path);
      await _settle(tester);
      expect(find.byType(Scaffold), findsWidgets, reason: path);
      expect(
        router.routeInformationProvider.value.uri.path,
        path,
        reason: path,
      );
    }
    // The exam route looks its entry up in the DB: let that query finish.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await _settle(tester);
  });
}

/// The code field autofocuses (blinking caret), so `pumpAndSettle` never ends.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}
