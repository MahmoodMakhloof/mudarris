import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';

Widget _wrap(
  Widget child, {
  ThemeData? theme,
  TextDirection direction = TextDirection.rtl,
}) => MaterialApp(
  theme: theme ?? MdTheme.light(),
  home: Directionality(
    textDirection: direction,
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  group('MdButton', () {
    testWidgets(
      'loading shows a spinner, hides the label and keeps the width',
      (tester) async {
        await tester.pumpWidget(_wrap(const MdButton(label: 'حفظ التغييرات')));
        final idleWidth = tester.getSize(find.byType(MdButton)).width;
        expect(find.text('حفظ التغييرات'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        await tester.pumpWidget(
          _wrap(const MdButton(label: 'حفظ التغييرات', loading: true)),
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('حفظ التغييرات'), findsNothing);
        expect(tester.getSize(find.byType(MdButton)).width, idleWidth);
        expect(
          tester.getSize(find.byType(CircularProgressIndicator)),
          const Size.square(18),
        );
      },
    );

    testWidgets('a disabled button is dimmed to 40% and ignores taps', (
      tester,
    ) async {
      await tester.pumpWidget(_wrap(const MdButton(label: 'إرسال')));
      await tester.tap(find.byType(MdButton));
      await tester.pump();

      final opacity = tester.widget<Opacity>(
        find.descendant(
          of: find.byType(MdButton),
          matching: find.byType(Opacity),
        ),
      );
      expect(opacity.opacity, 0.4);
    });

    testWidgets('a loading button is not dimmed, even without onPressed',
        (tester) async {
      await tester.pumpWidget(
        _wrap(const MdButton(label: 'إرسال', loading: true)),
      );
      final opacity = tester.widget<Opacity>(
        find.descendant(
          of: find.byType(MdButton),
          matching: find.byType(Opacity),
        ),
      );
      expect(opacity.opacity, 1);
    });

    testWidgets('a loading button does not call back on tap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(MdButton(label: 'إرسال', loading: true, onPressed: () => taps++)),
      );
      await tester.tap(find.byType(MdButton));
      await tester.pump();
      expect(taps, 0);
    });

    testWidgets('an enabled button calls back on tap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(MdButton(label: 'إرسال', onPressed: () => taps++)),
      );
      await tester.tap(find.byType(MdButton));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('expand fills the available width', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 300,
            child: MdButton(label: 'دخول', expand: true, onPressed: () {}),
          ),
        ),
      );
      expect(tester.getSize(find.byType(MdButton)).width, 300);
    });

    testWidgets('primary is gold on onGold, danger is warn on warnSoft', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MdButton(label: 'أساسي', onPressed: () {}),
              MdButton(
                label: 'حذف',
                kind: MdButtonKind.danger,
                onPressed: () {},
              ),
            ],
          ),
        ),
      );
      Color fill(String label) => tester
          .widget<Material>(
            find
                .ancestor(of: find.text(label), matching: find.byType(Material))
                .first,
          )
          .color!;
      Color ink(String label) =>
          tester.widget<Text>(find.text(label)).style!.color!;

      expect(fill('أساسي'), mdLight.gold);
      expect(ink('أساسي'), mdLight.onGold);
      expect(fill('حذف'), mdLight.warnSoft);
      expect(ink('حذف'), mdLight.warn);
    });

    testWidgets('secondary is onyx in light and ivory in dark', (tester) async {
      Color fill() => tester
          .widget<Material>(
            find
                .ancestor(
                  of: find.text('ثانوي'),
                  matching: find.byType(Material),
                )
                .first,
          )
          .color!;
      const button = MdButton(label: 'ثانوي', kind: MdButtonKind.secondary);

      await tester.pumpWidget(_wrap(button));
      expect(fill(), MdPalette.onyx);

      await tester.pumpWidget(_wrap(button, theme: MdTheme.dark()));
      await tester.pumpAndSettle();
      expect(fill(), MdPalette.ivory);
    });
  });

  group('MdListRow', () {
    testWidgets('trailing sits on the left of the title in RTL', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const MdListRow(
            title: 'تالتة ثانوي – أ',
            subtitle: '4:00 م – سنتر النور',
            trailing: MdPill(label: 'جاهز'),
          ),
        ),
      );
      final trailing = tester.getCenter(find.byType(MdPill));
      final title = tester.getCenter(find.text('تالتة ثانوي – أ'));
      expect(trailing.dx, lessThan(title.dx));
    });

    testWidgets('trailing sits on the right of the title in LTR', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const MdListRow(
            title: 'Group A',
            trailing: MdPill(label: 'Ready'),
          ),
          direction: TextDirection.ltr,
        ),
      );
      expect(
        tester.getCenter(find.byType(MdPill)).dx,
        greaterThan(tester.getCenter(find.text('Group A')).dx),
      );
    });

    testWidgets('onTap fires', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(MdListRow(title: 'فاتورة نوفمبر', onTap: () => taps++)),
      );
      await tester.tap(find.text('فاتورة نوفمبر'));
      expect(taps, 1);
    });
  });

  group('MdPill', () {
    testWidgets('ok tone uses the ok text colour', (tester) async {
      await tester.pumpWidget(
        _wrap(const MdPill(label: 'مدفوعة', tone: MdPillTone.ok)),
      );
      final text = tester.widget<Text>(find.text('مدفوعة'));
      expect(text.style!.color, mdLight.ok);
    });

    testWidgets('warn tone follows the dark theme', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const MdPill(label: 'متأخرة', tone: MdPillTone.warn),
          theme: MdTheme.dark(),
        ),
      );
      expect(
        tester.widget<Text>(find.text('متأخرة')).style!.color,
        mdDark.warn,
      );
    });
  });

  group('MdBottomNav', () {
    const items = [
      MdNavItem(icon: Icons.home_outlined, label: 'الرئيسية'),
      MdNavItem(icon: Icons.people_outline, label: 'الطلاب'),
      MdNavItem(icon: Icons.groups_outlined, label: 'المجموعات'),
      MdNavItem(icon: Icons.receipt_long_outlined, label: 'الفواتير'),
    ];

    testWidgets('tapping the third item calls onChanged(2)', (tester) async {
      final calls = <int>[];
      await tester.pumpWidget(
        _wrap(MdBottomNav(items: items, index: 0, onChanged: calls.add)),
      );
      await tester.tap(find.text('المجموعات'));
      expect(calls, [2]);
    });

    testWidgets('active item is onyx in light and gold in dark', (
      tester,
    ) async {
      Color labelColor(WidgetTester t) =>
          t.widget<Text>(find.text('الرئيسية')).style!.color!;

      await tester.pumpWidget(
        _wrap(MdBottomNav(items: items, index: 0, onChanged: (_) {})),
      );
      expect(labelColor(tester), mdLight.text);
      expect(
        tester.widget<Text>(find.text('الطلاب')).style!.color,
        mdLight.textMuted,
      );

      await tester.pumpWidget(
        _wrap(
          MdBottomNav(items: items, index: 0, onChanged: (_) {}),
          theme: MdTheme.dark(),
        ),
      );
      await tester.pumpAndSettle();
      expect(labelColor(tester), mdDark.gold);
    });
  });

  group('showMdDialog', () {
    testWidgets('shows title, body and actions', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => MdButton(
              label: 'افتح',
              onPressed: () => showMdDialog<void>(
                context,
                title: 'حذف الطالب؟',
                body: 'مش هتقدر ترجع في الخطوة دي.',
                actions: [
                  MdButton(
                    label: 'إلغاء',
                    kind: MdButtonKind.ghost,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('افتح'));
      await tester.pumpAndSettle();
      expect(find.text('حذف الطالب؟'), findsOneWidget);
      expect(find.text('مش هتقدر ترجع في الخطوة دي.'), findsOneWidget);

      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(find.text('حذف الطالب؟'), findsNothing);
    });
  });

  group('misc', () {
    testWidgets('MdEmptyState shows a 48 px shadda mark', (tester) async {
      await tester.pumpWidget(
        _wrap(const MdEmptyState(title: 'مفيش طلاب لسه')),
      );
      expect(tester.getSize(find.byType(MdShaddaMark)), const Size.square(48));
    });

    testWidgets('MdShaddaMark paints the brand shadda path, not a placeholder', (
      tester,
    ) async {
      await tester.pumpWidget(_wrap(const MdShaddaMark(size: 100)));
      final paint = tester.renderObject(
        find.descendant(
          of: find.byType(MdShaddaMark),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(paint, paintsExactlyCountTimes(#drawCircle, 0));
      // The mark is fitted to the box width: the left and right tips are
      // inked, the box corners and the gap under the middle cusp are not.
      expect(
        paint,
        paints..path(
          includes: const [Offset(50, 40)],
          excludes: const [Offset(1, 1), Offset(99, 99), Offset(50, 60)],
        ),
      );
    });

    test('mdShaddaPath is the outlined brand mark (absolute M/L/Z only)', () {
      expect(mdShaddaPath, startsWith('M'));
      expect(mdShaddaPath, endsWith('Z'));
      expect(mdShaddaPath, isNot(contains(RegExp('[^MLZ0-9. -]'))));
    });

    testWidgets('MdGoldText paints through a ShaderMask', (tester) async {
      await tester.pumpWidget(_wrap(const MdGoldText('48,250 ج')));
      expect(
        find.ancestor(
          of: find.text('48,250 ج'),
          matching: find.byType(ShaderMask),
        ),
        findsOneWidget,
      );
    });

    testWidgets('MdStatCard renders the value in gold text with progress', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const MdStatCard(
            caption: 'تحصيل نوفمبر',
            value: '48,250 ج',
            badge: '82% من المتوقع',
            progress: 0.82,
            footerStart: '37 فاتورة متأخرة',
            footerEnd: '10,600 ج متبقي',
          ),
        ),
      );
      expect(find.widgetWithText(MdGoldText, '48,250 ج'), findsOneWidget);
      expect(find.text('82% من المتوقع'), findsOneWidget);
      expect(find.text('10,600 ج متبقي'), findsOneWidget);
    });

    testWidgets('MdTextField shows label, hint and error', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const MdTextField(
            label: 'رقم الموبايل',
            hint: '01xxxxxxxxx',
            error: 'الرقم مش صحيح',
            keyboardType: TextInputType.phone,
          ),
        ),
      );
      expect(find.text('رقم الموبايل'), findsOneWidget);
      expect(find.text('01xxxxxxxxx'), findsOneWidget);
      expect(find.text('الرقم مش صحيح'), findsOneWidget);
    });
  });

  group('MdTextField input params (P3-23)', () {
    testWidgets('forwards the optional input parameters to the TextField', (
      tester,
    ) async {
      final changed = <String>[];
      final submitted = <String>[];
      await tester.pumpWidget(
        _wrap(
          MdTextField(
            label: 'المبلغ',
            maxLines: 1,
            maxLength: 6,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: changed.add,
            onSubmitted: submitted.add,
            textInputAction: TextInputAction.done,
            autofocus: true,
            prefix: const Icon(Icons.payments_outlined),
          ),
        ),
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.maxLines, 1);
      expect(field.maxLength, 6);
      expect(field.decoration!.counterText, '');
      expect(field.textDirection, TextDirection.ltr);
      expect(field.textInputAction, TextInputAction.done);
      expect(field.autofocus, isTrue);
      expect(field.enabled, isNull); // TextField default (enabled)
      expect(field.readOnly, isFalse);
      expect(field.decoration!.prefixIcon, isA<Icon>());

      await tester.enterText(find.byType(TextField), '12ab3');
      expect(changed.last, '123');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      expect(submitted, ['123']);
    });

    testWidgets('enabled false and readOnly are forwarded', (tester) async {
      await tester.pumpWidget(
        _wrap(const MdTextField(label: 'كود', enabled: false, readOnly: true)),
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.enabled, isFalse);
      expect(field.readOnly, isTrue);
    });

    testWidgets('defaults keep the previous single-line field', (tester) async {
      await tester.pumpWidget(_wrap(const MdTextField(label: 'الاسم')));
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.maxLines, 1);
      expect(field.maxLength, isNull);
      expect(field.decoration!.counterText, isNull);
      expect(field.textDirection, isNull);
      expect(field.decoration!.prefixIcon, isNull);
    });
  });
}
