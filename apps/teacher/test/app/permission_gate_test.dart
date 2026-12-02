import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/app/permission_gate.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';

import '../support/fake_auth_cubit.dart';
import '../support/pump_app.dart';

Future<void> pumpGate(WidgetTester tester, AuthState s, String perm) async {
  await tester.pumpWidget(
    wrapApp(
      FakeAuthCubit(s),
      PermissionGate(perm: perm, child: const Text('تحصيل')),
    ),
  );
}

void main() {
  testWidgets('shows the child when the permission is held', (tester) async {
    await pumpGate(
      tester,
      readyAs('cashier', ['collect_payments']),
      'collect_payments',
    );
    expect(find.text('تحصيل'), findsOneWidget);
  });

  testWidgets('renders nothing without the permission', (tester) async {
    await pumpGate(
      tester,
      readyAs('cashier', ['view_payments']),
      'collect_payments',
    );
    expect(find.text('تحصيل'), findsNothing);
  });

  testWidgets('the owner has every permission', (tester) async {
    await pumpGate(tester, readyAs('owner'), 'collect_payments');
    expect(find.text('تحصيل'), findsOneWidget);
  });

  testWidgets('no session, no permission', (tester) async {
    await pumpGate(tester, const AuthSignedOut(), 'collect_payments');
    expect(find.text('تحصيل'), findsNothing);
  });

  testWidgets('context.can follows the claims', (tester) async {
    late bool can;
    late bool cannot;
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('cashier', ['view_students'])),
        Builder(
          builder: (context) {
            can = context.can('view_students');
            cannot = context.can('view_exams');
            return const SizedBox();
          },
        ),
      ),
    );
    expect(can, isTrue);
    expect(cannot, isFalse);
  });
}
