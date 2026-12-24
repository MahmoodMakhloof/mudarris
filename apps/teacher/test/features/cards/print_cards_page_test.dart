import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/repos/access_codes_repository.dart';
import 'package:mudarris_teacher/features/cards/print_cards_page.dart';

import '../../support/fake_auth_cubit.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    List<String> perms, {
    required List<Uint8List> printed,
    AccessCodesAccess? codes,
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('staff', perms)),
        PrintCardsPage(
          students: FakeStudentsAccess([studentEntry('s1')]),
          profile: FakeProfileAccess(profileJson()),
          accessCodes: codes,
          print: (pdf, name) async => printed.add(pdf),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('without view_students the page fails closed', (tester) async {
    await pump(tester, const [], printed: []);
    expect(find.text('مش متاح ليك'), findsOneWidget);
    expect(find.byKey(const Key('cardsPrint')), findsNothing);
  });

  testWidgets('without manage_access_codes only the card QR is printed', (
    tester,
  ) async {
    final printed = <Uint8List>[];
    final codes = _Codes();
    await pump(tester, const ['view_students'], printed: printed, codes: codes);
    expect(find.byKey(const Key('cardsNoCodes')), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('cardsPrint')));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pump();
    expect(printed, hasLength(1));
    expect(codes.calls, 0);
  });
}

class _Codes extends FakeAccessCodes {
  int calls = 0;

  @override
  Future<AccessCodes> codes(String studentId) {
    calls++;
    return super.codes(studentId);
  }
}
