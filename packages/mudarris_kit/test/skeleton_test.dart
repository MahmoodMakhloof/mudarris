import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: MdTheme.light(),
  home: Scaffold(
    body: Align(alignment: AlignmentDirectional.topStart, child: child),
  ),
);

void main() {
  testWidgets('line has the given width and height', (tester) async {
    await tester.pumpWidget(_wrap(const KitSkeleton.line(width: 120)));
    expect(tester.getSize(find.byType(KitSkeleton)), const Size(120, 12));
  });

  testWidgets('box has the given size', (tester) async {
    await tester.pumpWidget(
      _wrap(const KitSkeleton.box(width: 80, height: 64)),
    );
    expect(tester.getSize(find.byType(KitSkeleton)), const Size(80, 64));
  });

  testWidgets(
    'is painted with the hairline token and excluded from semantics',
    (tester) async {
      await tester.pumpWidget(_wrap(const KitSkeleton.line(width: 40)));
      final box = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(KitSkeleton),
          matching: find.byType(DecoratedBox),
        ),
      );
      expect((box.decoration as BoxDecoration).color, mdLight.hairline);
      expect(
        find.descendant(
          of: find.byType(KitSkeleton),
          matching: find.byType(ExcludeSemantics),
        ),
        findsOneWidget,
      );
    },
  );
}
