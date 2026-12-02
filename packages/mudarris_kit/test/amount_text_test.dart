import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: MdTheme.light(),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: Center(child: child)),
  ),
);

/// Every string painted under [finder]'s subtree.
List<String> _paintedText(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((r) => r.text.toPlainText())
    .toList();

final _anyDigit = RegExp('[0-9\u0660-\u0669\u06F0-\u06F9]');

void main() {
  group('AmountText', () {
    testWidgets('shows the grouped amount and the currency', (tester) async {
      await tester.pumpWidget(_wrap(AmountText(Money.parse('48250'))));
      expect(find.text('48,250 ج.م'), findsOneWidget);
    });

    testWidgets('keeps piastres', (tester) async {
      await tester.pumpWidget(_wrap(AmountText(Money.parse('1250.5'))));
      expect(find.text('1,250.50 ج.م'), findsOneWidget);
    });

    testWidgets('hidden shows no digit at all', (tester) async {
      await tester.pumpWidget(
        _wrap(AmountText(Money.parse('48250'), hidden: true)),
      );
      final painted = _paintedText(tester);
      expect(painted, isNotEmpty);
      for (final t in painted) {
        expect(_anyDigit.hasMatch(t), isFalse, reason: t);
      }
      expect(find.text('•••'), findsOneWidget);
    });

    testWidgets('hero uses MdGoldText at MdType.displayL', (tester) async {
      await tester.pumpWidget(
        _wrap(AmountText(Money.parse('48250'), size: AmountSize.hero)),
      );
      final gold = tester.widget<MdGoldText>(find.byType(MdGoldText));
      expect(gold.text, '48,250 ج.م');
      expect(gold.style!.fontSize, MdType.displayL.fontSize);
      expect(gold.style!.fontFamily, MdType.displayL.fontFamily);
    });

    testWidgets('hidden hero is still gold and shows no digit', (tester) async {
      await tester.pumpWidget(
        _wrap(
          AmountText(Money.parse('48250'), size: AmountSize.hero, hidden: true),
        ),
      );
      expect(tester.widget<MdGoldText>(find.byType(MdGoldText)).text, '•••');
    });

    testWidgets('body and title are not gold', (tester) async {
      for (final size in [AmountSize.body, AmountSize.title]) {
        await tester.pumpWidget(
          _wrap(AmountText(Money.parse('10'), size: size)),
        );
        expect(find.byType(MdGoldText), findsNothing);
      }
    });

    test('a negative amount isolates the number so the minus stays left', () {
      expect(AmountText.label(Money.parse('-10.5')), '\u2066-10.50\u2069 ج.م');
      expect(AmountText.label(Money.parse('10')), '10 ج.م');
    });

    test('letterSpacing is 0 in every size (ruling P0-LS)', () {
      for (final size in AmountSize.values) {
        expect(AmountText.styleFor(size).letterSpacing, 0, reason: '$size');
      }
    });
  });
}
