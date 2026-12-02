import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/features/code_entry/code_entry_page.dart';
import 'package:mudarris_family/features/code_entry/code_formatter.dart';
import 'package:mudarris_family/features/code_entry/redeem_cubit.dart';

import '../../support/ffi_db_opener.dart';

TextEditingValue _fmt(String t) => const AccessCodeFormatter().formatEditUpdate(
  TextEditingValue.empty,
  TextEditingValue(
    text: t,
    selection: TextSelection.collapsed(offset: t.length),
  ),
);

void main() {
  group('AccessCodeFormatter', () {
    test('groups by four, upper-cases, strips punctuation, caps at 12', () {
      expect(_fmt('k7m2qx9pabcdzzzz').text, 'K7M2-QX9P-ABCD');
      expect(_fmt('k7m2 - qx9p').text, 'K7M2-QX9P');
      expect(_fmt('k7m2').text, 'K7M2');
      expect(_fmt('').text, '');
    });
    test('accepts Arabic-Indic digits', () {
      expect(_fmt('٠١٢٣٤').text, '0123-4');
    });
    test('a pasted QR link is reduced to its code', () {
      expect(
        _fmt('https://mudarris.online/k/k7m2-qx9p-abcd').text,
        'K7M2-QX9P-ABCD',
      );
    });
    test('cursor sits after the last typed character', () {
      expect(_fmt('k7m2q').selection.baseOffset, 6);
    });
  });

  group('page', () {
    late Database db;
    late RedeemCubit cubit;
    var requests = 0;

    setUp(() async {
      requests = 0;
      db = await FfiDbOpener().open();
      cubit = RedeemCubit(
        api: FamilyApi(
          ApiClient(
            baseUrl: Uri.parse('https://mudarris.online/api'),
            http: MockClient((r) async {
              requests++;
              return http.Response(
                '{"error":{"code":"rate_limited","message":"x"}}',
                429,
                headers: {'content-type': 'application/json'},
              );
            }),
          ),
        ),
        keyring: KeyringStore(db, FakeSecureKv()),
        groups: ChildGroups(db),
      );
    });
    tearDown(() async {
      await cubit.close();
      await db.close();
    });

    Future<void> pump(WidgetTester t) => t.pumpWidget(
      FamilyApp(
        router: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => BlocProvider.value(
                value: cubit,
                child: const CodeEntryPage(),
              ),
            ),
          ],
        ),
      ),
    );

    testWidgets(
      'the field is LTR, formats while typing, shows the card message',
      (t) async {
        await pump(t);
        await t.pumpAndSettle();
        final field = t.widget<TextField>(find.byType(TextField));
        expect(field.textDirection, TextDirection.ltr);
        await t.enterText(find.byType(TextField), 'k7m2qx9p');
        expect(field.controller!.text, 'K7M2-QX9P');
        await t.tap(find.widgetWithText(MdButton, 'تأكيد'));
        await t.pump();
        expect(
          find.text('هذا كود الحضور. امسح كود ولي الأمر أو الطالب.'),
          findsOneWidget,
        );
        expect(requests, 0);
      },
    );

    testWidgets('a short code shows the format message', (t) async {
      await pump(t);
      await t.enterText(find.byType(TextField), 'abc');
      await t.tap(find.widgetWithText(MdButton, 'تأكيد'));
      await t.pump();
      expect(find.text('الكود غير صحيح: 12 حرفًا/رقمًا'), findsOneWidget);
    });

    testWidgets('the button is disabled after a 429', (t) async {
      await pump(t);
      await t.enterText(find.byType(TextField), 'K7M2QX9PABCD');
      await t.runAsync(() async {
        await t.tap(find.widgetWithText(MdButton, 'تأكيد'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await t.pump();
      expect(find.text('محاولات كثيرة، حاول بعد دقيقة'), findsOneWidget);
      expect(
        t.widget<MdButton>(find.widgetWithText(MdButton, 'تأكيد')).onPressed,
        isNull,
      );
      // Re-enabling after 6 s is covered with fakeAsync in redeem_cubit_test.
    });
  });
}
