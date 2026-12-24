import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/core/pdf_out.dart';
import 'package:mudarris_teacher/data/repos/access_codes_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/features/cards/card_preview.dart';
import 'package:mudarris_teacher/features/cards/print_cards_page.dart';

import '../../support/eventually.dart';
import '../../support/fake_auth_cubit.dart';
import '../../support/fake_groups.dart';
import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';
import '../../support/fake_templates.dart';
import '../../support/pump_app.dart';

void main() {
  late FakeTemplatesAccess rounds;
  late List<String> out;

  /// What the printer answers: false is a print that was called off.
  late bool went;

  setUp(() {
    rounds = FakeTemplatesAccess();
    out = [];
    went = true;
  });

  final three = [
    studentEntry('s1', name: 'أحمد علي', groupId: 'g1'),
    studentEntry('s2', name: 'منى سعيد', groupId: 'g1'),
    studentEntry('s3', name: 'يوسف حسن', groupId: 'g2'),
  ];

  PdfOut to(String where) => (pdf, name) async {
    out.add('$where:$name');
    return went;
  };

  Future<void> pump(
    WidgetTester tester,
    List<String> perms, {
    AccessCodesAccess? codes,
    String? studentId,
  }) async {
    tallScreen(tester);
    await tester.pumpWidget(
      wrapApp(
        FakeAuthCubit(readyAs('staff', perms)),
        PrintCardsPage(
          key: UniqueKey(),
          students: FakeStudentsAccess(three),
          groups: FakeGroupsAccess([
            for (final (id, name) in [('g1', 'الأولى'), ('g2', 'التانية')])
              GroupEntry(
                GroupRow.fromJson(groupJson(id, name: name)),
                pending: false,
              ),
          ]),
          profile: FakeProfileAccess(profileJson()),
          accessCodes: codes,
          rounds: rounds,
          studentId: studentId,
          print: to('print'),
          share: to('share'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The PDF is built for real, which takes its time outside the fake clock.
  Future<void> send(WidgetTester tester, String key) async {
    final before = out.length;
    await tester.runAsync(() async {
      await tester.tap(find.byKey(Key(key)));
      await eventually(() => out.length > before);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
  }

  bool on(WidgetTester tester, String id) => tester
      .widget<Checkbox>(
        find.descendant(
          of: find.byKey(Key('card:$id')),
          matching: find.byType(Checkbox),
        ),
      )
      .value!;

  testWidgets('without view_students the page fails closed', (tester) async {
    await pump(tester, const []);
    expect(find.text('مش متاح ليك'), findsOneWidget);
    expect(find.byKey(const Key('cardsPrint')), findsNothing);
  });

  testWidgets('without manage_access_codes only the card QR is printed', (
    tester,
  ) async {
    final codes = _Codes();
    await pump(tester, const ['view_students'], codes: codes);
    expect(find.byKey(const Key('cardsNoCodes')), findsOneWidget);
    await send(tester, 'cardsPrint');
    expect(out, ['print:student-cards']);
    expect(codes.calls, 0);
  });

  testWidgets('a printed card is remembered: next time only the new ones', (
    tester,
  ) async {
    await pump(tester, const ['view_students']);
    expect(find.text('3 بطاقات على ورقة واحدة A4'), findsOneWidget);
    // One is left for later.
    await tester.tap(find.byKey(const Key('card:s3')));
    await tester.pumpAndSettle();
    expect(find.text('بطاقتين على ورقة واحدة A4'), findsOneWidget);
    await send(tester, 'cardsPrint');
    expect(rounds.sent['cards'], {'s1', 's2'});
    expect(on(tester, 's1'), isFalse);
    expect(on(tester, 's3'), isTrue);
    expect(find.text('معاه بطاقة'), findsNWidgets(2));

    await pump(tester, const ['view_students']);
    expect(find.text('هتطبع لمين؟ (1 من 3)'), findsOneWidget);
  });

  testWidgets('a print called off, or a file never printed, gives no card', (
    tester,
  ) async {
    await pump(tester, const ['view_students']);
    went = false;
    await send(tester, 'cardsPrint');
    expect(rounds.sent['cards'], isNull);
    expect(find.text('هتطبع لمين؟ (3 من 3)'), findsOneWidget);

    went = true;
    await send(tester, 'cardsShare');
    expect(out.last, 'share:student-cards');
    expect(rounds.sent['cards'], hasLength(3));
    expect(find.byKey(const Key('cardsAllHave')), findsOneWidget);
    expect(
      tester.widget<MdButton>(find.byKey(const Key('cardsPrint'))).onPressed,
      isNull,
    );
    await tester.tap(find.text('لسه ماتطبعتش'));
    await tester.pumpAndSettle();
    expect(rounds.sent['cards'], isEmpty);
    expect(find.text('هتطبع لمين؟ (3 من 3)'), findsOneWidget);
  });

  testWidgets('one group, and everybody again when the cards change', (
    tester,
  ) async {
    rounds.sent['cards'] = {'s1', 's2', 's3'};
    await pump(tester, const ['view_students']);
    await tester.tap(find.byKey(const Key('cardsGroup:g1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('card:s3')), findsNothing);
    await tester.tap(find.text('علّم الكل'));
    await tester.pumpAndSettle();
    expect(find.text('هتطبع لمين؟ (2 من 2)'), findsOneWidget);
    await tester.tap(find.text('شيل الكل'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cardsAllHave')), findsOneWidget);
  });

  testWidgets('a lost card is asked for by its student, and shown first', (
    tester,
  ) async {
    rounds.sent['cards'] = {'s1', 's2', 's3'};
    await pump(tester, const ['view_students'], studentId: 's2');
    expect(on(tester, 's1'), isFalse);
    expect(on(tester, 's2'), isTrue);
    expect(find.text('بطاقة واحدة على ورقة واحدة A4'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CardPreview),
        matching: find.text('منى سعيد'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('codes that did not come are named, and the rest can go', (
    tester,
  ) async {
    final codes = _Codes()..noCodes = {'s2'};
    await pump(tester, const [
      'view_students',
      'manage_access_codes',
    ], codes: codes);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('cardsPrint')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(out, isEmpty);
    expect(find.textContaining('منى سعيد'), findsNWidgets(2));
    await send(tester, 'cardsPrintComplete');
    expect(rounds.sent['cards'], {'s1', 's3'});
    expect(on(tester, 's2'), isTrue);
  });
}

class _Codes extends FakeAccessCodes {
  int calls = 0;
  Set<String> noCodes = {};

  @override
  Future<AccessCodes> codes(String studentId) {
    calls++;
    if (noCodes.contains(studentId)) throw Exception('offline');
    return super.codes(studentId);
  }
}
