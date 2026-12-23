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

    testWidgets('hero uses MdRollingText at MdType.displayL', (tester) async {
      await tester.pumpWidget(
        _wrap(AmountText(Money.parse('48250'), size: AmountSize.hero)),
      );
      final hero = tester.widget<MdRollingText>(find.byType(MdRollingText));
      expect(hero.text, '48,250 ج.م');
      expect(hero.style!.fontSize, MdType.displayL.fontSize);
      expect(hero.style!.fontFamily, MdType.displayL.fontFamily);
    });

    testWidgets('hidden hero still shows no digit', (tester) async {
      await tester.pumpWidget(
        _wrap(
          AmountText(Money.parse('48250'), size: AmountSize.hero, hidden: true),
        ),
      );
      expect(tester.widget<MdRollingText>(find.byType(MdRollingText)).text, '•••');
    });

    testWidgets('body and title do not roll', (tester) async {
      for (final size in [AmountSize.body, AmountSize.title]) {
        await tester.pumpWidget(
          _wrap(AmountText(Money.parse('10'), size: size)),
        );
        expect(find.byType(MdRollingText), findsNothing);
      }
    });

    test('a negative amount isolates the number so the minus stays left', () {
      expect(AmountText.label(Money.parse('-10.5')), '\u2066-10.50\u2069 ج.م');
      expect(AmountText.label(Money.parse('10')), '10 ج.م');
    });

    testWidgets('a negative amount reads as سالب ... جنيه', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(AmountText(Money.parse('-1250.5'))));
      expect(find.bySemanticsLabel('سالب 1,250.50 جنيه'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a hidden amount reads as مبلغ مخفي, not the mask', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(AmountText(Money.parse('48250'), hidden: true)),
      );
      expect(find.bySemanticsLabel('مبلغ مخفي'), findsOneWidget);
      expect(find.bySemanticsLabel('•••'), findsNothing);
      handle.dispose();
    });

    testWidgets('a large body amount scales down instead of clipping', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(width: 60, child: AmountText(Money.parse('999999999.99'))),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(AmountText),
          matching: find.byType(FittedBox),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSize(find.byType(AmountText)).width,
        lessThanOrEqualTo(60),
      );
      final text = tester.widget<Text>(find.text('999,999,999.99 ج.م'));
      expect(text.overflow, isNot(TextOverflow.fade));
      expect(text.overflow, isNot(TextOverflow.clip));
    });

    test('letterSpacing is 0 in every size (ruling P0-LS)', () {
      for (final size in AmountSize.values) {
        expect(AmountText.styleFor(size).letterSpacing, 0, reason: '$size');
      }
    });
  });
}
