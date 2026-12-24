import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/app/router.dart';
import 'package:mudarris_teacher/features/settings/pay_to_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/pump_app.dart';

void main() {
  late FakeProfileAccess profile;

  Future<void> pump(
    WidgetTester tester, {
    String? wallet,
    String? instapay,
    String role = 'owner',
  }) async {
    tallScreen(tester);
    profile = FakeProfileAccess(
      profileJson(payWallet: wallet, payInstapay: instapay),
    );
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs(role, const ['manage_settings'])),
        PayToPage(profile: profile),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(TextField),
  );

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();
  }

  testWidgets('kept in one form, and the reminder is read as it will be sent', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const Key('payToPreview')), findsNothing);
    await tester.enterText(field('payWallet'), '+20 101 234 5678');
    await tester.enterText(field('payInstapay'), 'Ahmed');
    await tester.pump();
    expect(
      find.text('للتحويل: محفظة 01012345678، أو إنستاباي ahmed@instapay'),
      findsOneWidget,
    );
    await save(tester);
    expect(profile.patches, [
      {'payWallet': '01012345678', 'payInstapay': 'ahmed@instapay'},
    ]);
    expect(
      tester.widget<TextField>(field('payInstapay')).controller!.text,
      'ahmed@instapay',
    );
    // Nothing changed since: nothing is sent.
    await save(tester);
    expect(profile.patches, hasLength(1));
  });

  testWidgets('a wrong number or address is not saved', (tester) async {
    await pump(tester, wallet: '01012345678');
    await tester.enterText(field('payWallet'), '0221234567');
    await tester.enterText(field('payInstapay'), 'https://example.com/pay');
    await save(tester);
    expect(find.textContaining('اكتب رقم موبايل مصري'), findsOneWidget);
    expect(find.textContaining('اكتب عنوانك زي'), findsOneWidget);
    expect(profile.patches, isEmpty);
  });

  testWidgets('emptied is taken off, and only that is sent', (tester) async {
    await pump(tester, wallet: '01012345678', instapay: 'ahmed@instapay');
    await tester.enterText(field('payWallet'), '');
    await save(tester);
    expect(profile.patches, [
      {'payWallet': null},
    ]);
  });

  testWidgets('nobody but the owner sees it', (tester) async {
    await pump(tester, wallet: '01012345678', role: 'supervisor');
    expect(find.byType(TextField), findsNothing);
    expect(
      authRedirect(
        readyAs('supervisor', const ['manage_settings']),
        kPayToRoute,
      ),
      '/more/settings',
    );
    expect(authRedirect(readyAs('owner'), kPayToRoute), isNull);
  });
}
