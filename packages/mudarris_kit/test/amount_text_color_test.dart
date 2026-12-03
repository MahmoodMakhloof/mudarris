import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

void main() {
  Future<Text> pumpText(WidgetTester t, AmountText w) async {
    await t.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: Scaffold(body: w),
      ),
    );
    return t.widget<Text>(find.byType(Text));
  }

  testWidgets('an explicit colour overrides the theme text colour', (t) async {
    final text = await pumpText(
      t,
      AmountText(Money.parse('10'), color: mdLight.warn),
    );
    expect(text.style?.color, mdLight.warn);
  });

  testWidgets('no colour keeps the theme text colour', (t) async {
    final text = await pumpText(t, AmountText(Money.parse('10')));
    final c = MdColors.of(t.element(find.byType(AmountText)));
    expect(text.style?.color, c.text);
  });
}
