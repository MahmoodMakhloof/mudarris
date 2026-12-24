import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';

void main() {
  // Flutter keeps a message that has an action until somebody presses it, over
  // the buttons of every next page.
  testWidgets('a message with an action leaves by itself, and can be used', (
    tester,
  ) async {
    var undone = 0;
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              page = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    void show() => ScaffoldMessenger.of(page).showSnackBar(
      mdActionSnackBar(
        message: 'اتسجّل',
        action: SnackBarAction(label: 'تراجع', onPressed: () => undone++),
      ),
    );

    show();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('اتسجّل'), findsOneWidget, reason: 'time to press it');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('اتسجّل'), findsNothing);

    show();
    await tester.pumpAndSettle();
    await tester.tap(find.text('تراجع'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('اتسجّل'), findsNothing);
  });

  testWidgets('over a bar of buttons it covers none of them', (tester) async {
    var pressed = 0;
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              page = context;
              return Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  height: 74,
                  width: double.infinity,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => pressed++,
                    child: const Text('الجاي'),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    ScaffoldMessenger.of(page).showSnackBar(
      mdActionSnackBar(
        message: 'اتسجّل',
        above: 74,
        action: SnackBarAction(label: 'تراجع', onPressed: () {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(400, 590));
    expect(pressed, 1);
    expect(
      tester.getBottomLeft(find.text('اتسجّل')).dy,
      lessThan(600 - 74),
    );
  });
}
