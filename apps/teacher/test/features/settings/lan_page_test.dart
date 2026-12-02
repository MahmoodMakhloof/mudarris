import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/settings/lan_exam_settings_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/pump_app.dart';

class _Source implements LanSecretSource {
  int version = 3;
  int rotations = 0;
  Object? loadError;
  Object? rotateError;

  @override
  Future<int> currentVersion() async {
    if (loadError != null) throw loadError!;
    return version;
  }

  @override
  Future<int> rotate() async {
    rotations++;
    if (rotateError != null) throw rotateError!;
    return ++version;
  }
}

void main() {
  testWidgets('shows the version; rotate asks first, then shows the new one', (
    tester,
  ) async {
    tallScreen(tester);
    final src = _Source();
    await tester.pumpWidget(
      wrapApp(FakeAuthCubit(readyAs('owner')), LanExamSettingsPage(source: src)),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('lanVersion'))).data, '3');
    await tester.tap(find.byKey(const Key('rotate')));
    await tester.pumpAndSettle();
    expect(src.rotations, 0, reason: 'confirm first');
    await tester.tap(find.text('تغيير السر').last);
    await tester.pumpAndSettle();
    expect(src.rotations, 1);
    expect(tester.widget<Text>(find.byKey(const Key('lanVersion'))).data, '4');
  });

  testWidgets('cancel keeps the secret', (tester) async {
    tallScreen(tester);
    final src = _Source();
    await tester.pumpWidget(
      wrapApp(FakeAuthCubit(readyAs('owner')), LanExamSettingsPage(source: src)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rotate')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(src.rotations, 0);
  });

  testWidgets('a rotate error is shown in Arabic, never raw', (tester) async {
    tallScreen(tester);
    final src = _Source()
      ..rotateError = const ApiException(
        status: 403,
        code: 'forbidden',
        message: 'Forbidden resource',
      );
    await tester.pumpWidget(
      wrapApp(FakeAuthCubit(readyAs('owner')), LanExamSettingsPage(source: src)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rotate')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير السر').last);
    await tester.pumpAndSettle();
    expect(find.text(errorMessageAr('forbidden')), findsOneWidget);
    expect(find.textContaining('Forbidden'), findsNothing);
  });

  testWidgets('without manage_settings nothing is shown', (tester) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('cashier', const ['collect_payments'])),
        LanExamSettingsPage(source: _Source()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rotate')), findsNothing);
  });
}
