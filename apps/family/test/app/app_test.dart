import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_family/app/app.dart';

void main() {
  testWidgets('every page ends above the buttons Android 15 draws over it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const Scaffold())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(FamilyApp(router: router));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(Scaffold)).bottom, 752);
  });
}
