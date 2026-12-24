import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/settings/data_page.dart';

import '../../support/fake_account.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/pump_app.dart';

void main() {
  late FakeAccountApi account;
  late List<(int, String)> shared;

  setUp(() {
    account = FakeAccountApi();
    shared = [];
  });

  Future<void> open(
    WidgetTester tester, {
    String role = 'owner',
    List<String> perms = const [],
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, perms)),
        DataPage(
          account: account,
          today: '2026-12-24',
          share: (bytes, name) async => shared.add((bytes.length, name)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('the copy goes to the phone\'s own sheet, named by its day', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'export');
    expect(shared, [(4, 'mudarris-2026-12-24.xlsx')]);

    account.error = NetworkException('no line');
    await tap(tester, 'export');
    expect(find.text('محتاج إنترنت. افتح النت وجرّب تاني.'), findsOneWidget);
    await tap(tester, 'export');
    expect(find.text('محتاج إنترنت. افتح النت وجرّب تاني.'), findsNothing);
    expect(shared, hasLength(2));
  });

  testWidgets(
    'the owner asks to be erased with his password, and may take it back',
    (tester) async {
      await open(tester);
      await tap(tester, 'askErasure');
      await tap(tester, 'sendErasure');
      expect(find.text('اكتب كلمة السر.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'wrong');
      await tap(tester, 'sendErasure');
      expect(find.text(errorMessageAr('wrong_password')), findsOneWidget);
      expect(account.asked, isNull);
      await tester.enterText(find.byType(TextField), 'secret123');
      await tap(tester, 'sendErasure');
      expect(find.byKey(const Key('erasurePassword')), findsNothing);
      expect(find.textContaining('طلبك وصل يوم 24 ديسمبر'), findsOneWidget);

      await tap(tester, 'withdrawErasure');
      expect(account.asked, isNull);
      expect(find.byKey(const Key('askErasure')), findsOneWidget);
    },
  );

  testWidgets('an assistant who may take copies sees no more than that', (
    tester,
  ) async {
    await open(tester, role: 'supervisor', perms: ['manage_backup']);
    expect(find.byKey(const Key('export')), findsOneWidget);
    expect(find.byKey(const Key('askErasure')), findsNothing);
  });

  testWidgets('without the permission there is nothing', (tester) async {
    await open(tester, role: 'assistant');
    expect(find.byKey(const Key('export')), findsNothing);
  });
}
