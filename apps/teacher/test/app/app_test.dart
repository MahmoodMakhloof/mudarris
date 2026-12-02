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
      TeacherApp(router: buildRouter(auth: auth), auth: auth),
    );
    await tester.pumpAndSettle();
    expect(find.text('تسجيل الدخول'), findsWidgets);
    expect(find.byType(Scaffold), findsWidgets);
  });
}
