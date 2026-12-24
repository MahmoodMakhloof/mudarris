import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/app/app.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';

import '../support/fake_auth_cubit.dart';

void main() {
  testWidgets('without a session the app opens the login page', (tester) async {
    final auth = FakeAuthCubit(const AuthSignedOut());
    await tester.pumpWidget(
      TeacherApp(
        router: buildRouter(auth: auth),
        auth: auth,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('تسجيل الدخول'), findsWidgets);
    expect(find.byType(Scaffold), findsWidgets);
  });

  testWidgets('every page ends above the buttons Android 15 draws over it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);
    final auth = FakeAuthCubit(const AuthSignedOut());
    await tester.pumpWidget(
      TeacherApp(
        router: buildRouter(auth: auth),
        auth: auth,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(Scaffold).last).bottom, 752);
  });
}
