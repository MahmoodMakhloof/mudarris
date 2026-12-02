import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

// Arabic-Indic and Persian digits are written as escapes (ruling P0-DIGITS
// bans the glyphs in source; see lint_test.dart).
const _ar250p5 = '\u0662\u0665\u0660\u066B\u0665'; // 250.5 with Arabic decimal
const _ar010_123 = '\u0660\u0661\u0660 \u0661\u0662\u0663'; // 010 123
const _fa42 = '\u06F4\u06F2'; // Persian 42

void main() {
  group('NormalizingController', () {
    test('money maps Arabic digits and the Arabic decimal separator', () {
      final c = NormalizingController.money()..text = _ar250p5;
      expect(c.text, '250.5');
    });

    test('money maps the Arabic comma and thousands separator to ","', () {
      final c = NormalizingController.money()
        ..text = '\u0661\u060C\u0662\u0665\u0660\u066C\u0660\u0660\u0660';
      expect(c.text, '1,250,000');
    });

    test('phone keeps spaces and maps digits', () {
      final c = NormalizingController.phone()..text = _ar010_123;
      expect(c.text, '010 123');
    });

    test('digits maps Persian digits', () {
      final c = NormalizingController.digits()..text = _fa42;
      expect(c.text, '42');
    });

    test('initial text is normalised too', () {
      expect(NormalizingController.money(text: _ar250p5).text, '250.5');
    });

    test('ASCII input is left untouched', () {
      final c = NormalizingController.phone()..text = '+20 (10) 1234-5678';
      expect(c.text, '+20 (10) 1234-5678');
    });

    test('the caret and composing range stay where they were', () {
      final c = NormalizingController.money();
      c.value = const TextEditingValue(
        text: _ar250p5,
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      );
      expect(c.text, '250.5');
      expect(c.selection, const TextSelection.collapsed(offset: 3));
      expect(c.value.composing, const TextRange(start: 0, end: 3));
    });

    test('each kind suggests a matching keyboard', () {
      expect(NormalizingController.digits().keyboardType, TextInputType.number);
      expect(NormalizingController.phone().keyboardType, TextInputType.phone);
      expect(
        NormalizingController.money().keyboardType,
        const TextInputType.numberWithOptions(decimal: true),
      );
    });

    testWidgets('typing Arabic digits into an MdTextField yields ASCII', (
      tester,
    ) async {
      final c = NormalizingController.money();
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: MdTheme.light(),
          home: Scaffold(
            body: MdTextField(label: 'المبلغ', controller: c),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), _ar250p5);
      await tester.pump();
      expect(c.text, '250.5');
      expect(find.text('250.5'), findsOneWidget);
      expect(c.selection, const TextSelection.collapsed(offset: 5));
    });
  });
}
