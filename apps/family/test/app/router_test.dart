import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/router.dart';

void main() {
  testWidgets('every Phase 4 route resolves and the app is RTL Arabic', (
    tester,
  ) async {
    final router = buildRouter();
    await tester.pumpWidget(FamilyApp(router: router));
    await tester.pumpAndSettle();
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
      await tester.pumpAndSettle();
      expect(find.byType(Scaffold), findsWidgets, reason: path);
      expect(
        router.routeInformationProvider.value.uri.path,
        path,
        reason: path,
      );
    }
  });
}
