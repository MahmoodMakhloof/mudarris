import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';

void main() {
  test('the first letter decides; a sum without one reads from the left', () {
    for (final t in [
      'What is the past of go?',
      '2 + 2 = ?',
      '3x + 5 = 11',
      '?',
      '',
      // The Arabic digits are not letters: a sum in them is written from the left too.
      '\u0662 + \u06F2 = 4',
    ]) {
      expect(readingDirection(t), TextDirection.ltr, reason: t);
    }
    for (final t in [
      'ما ناتج 2 + 2؟',
      '3س + 5 = 11',
      '(أ) الأول',
      '\u0662 + \u0662 = كام؟',
    ]) {
      expect(readingDirection(t), TextDirection.rtl, reason: t);
    }
  });

  testWidgets('an English question stands on the Arabic page\'s side', (
    tester,
  ) async {
    final typed = TextEditingController();
    addTearDown(typed.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Column(
              children: [
                const MdReadText('What is 2 + 2?'),
                const MdReadText('كام؟'),
                MdReadsAsTyped(
                  controller: typed,
                  builder: (_, direction) => MdTextField(
                    label: 'السؤال',
                    controller: typed,
                    textDirection: direction,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final english = tester.widget<Text>(find.text('What is 2 + 2?'));
    expect(english.textDirection, TextDirection.ltr);
    expect(english.textAlign, TextAlign.end);
    final arabic = tester.widget<Text>(find.text('كام؟'));
    expect(arabic.textDirection, TextDirection.rtl);
    expect(arabic.textAlign, TextAlign.start);

    TextField field() => tester.widget<TextField>(find.byType(TextField));
    expect(field().textDirection, TextDirection.rtl);
    await tester.enterText(find.byType(TextField), 'Choose the answer');
    await tester.pump();
    expect(field().textDirection, TextDirection.ltr);
    expect(field().textAlign, TextAlign.end);
    await tester.enterText(find.byType(TextField), 'اختار الإجابة');
    await tester.pump();
    expect(field().textDirection, TextDirection.rtl);
  });
}
