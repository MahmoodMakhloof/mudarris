import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

    testWidgets('a loading button is not dimmed, even without onPressed', (
      tester,
    ) async {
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

    testWidgets('primary is white on green, danger is warn on warnSoft', (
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

      expect(fill('أساسي'), mdLight.primary);
      expect(ink('أساسي'), mdLight.onPrimary);
      expect(fill('حذف'), mdLight.warnSoft);
      expect(ink('حذف'), mdLight.warn);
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

    testWidgets('the open page stands on a solid block of its section', (
      tester,
    ) async {
      const colored = [
        MdNavItem(icon: Icons.home_outlined, label: 'الرئيسية'),
        MdNavItem(
          icon: Icons.receipt_long_outlined,
          label: 'الفواتير',
          section: MdSection.money,
        ),
      ];
      Color label(String text) =>
          tester.widget<Text>(find.text(text)).style!.color!;
      Color? block() =>
          (tester
                      .widget<AnimatedContainer>(find.byType(AnimatedContainer))
                      .decoration
                  as BoxDecoration?)
              ?.color;

      for (final theme in [MdTheme.light(), MdTheme.dark()]) {
        for (final (i, section) in [
          (0, MdSection.home),
          (1, MdSection.money),
        ]) {
          await tester.pumpWidget(
            _wrap(
              MdBottomNav(items: colored, index: i, onChanged: (_) {}),
              theme: theme,
            ),
          );
          await tester.pumpAndSettle();
          expect(block(), section.color);
          expect(label(colored[i].label), section.on);
          expect(
            label(colored[1 - i].label),
            theme.extension<MdColors>()!.textMuted,
          );
        }
      }
    });

    testWidgets('one colour for every block: a teacher\'s own', (tester) async {
      await tester.pumpWidget(
        _wrap(
          MdBottomNav(
            items: items,
            index: 1,
            color: MdAccent.pink.color,
            onChanged: (_) {},
          ),
        ),
      );
      final block = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect((block.decoration! as BoxDecoration).color, MdAccent.pink.color);
    });
  });

  group('bands', () {
    MdColors at(WidgetTester t, String text) =>
        MdColors.of(t.element(find.text(text)));

    testWidgets('words on a band take its colour; paper on it keeps its own', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const MdBand(
            section: MdSection.attendance,
            overlap: MdCard(raised: true, child: Text('الأعداد')),
            child: Column(
              children: [
                Text('الحصة'),
                MdCard(child: Text('ورقة')),
              ],
            ),
          ),
        ),
      );
      expect(at(tester, 'الحصة').text, MdSection.attendance.on);
      expect(at(tester, 'الحصة').surface, MdSection.attendance.color);
      // The main button turns round on a band: paper, with the band's colour on it.
      expect(at(tester, 'الحصة').primary, MdPalette.paper);
      expect(at(tester, 'الحصة').onPrimary, MdSection.attendance.color);
      for (final paper in ['ورقة', 'الأعداد']) {
        expect(at(tester, paper).text, mdLight.text, reason: paper);
        expect(at(tester, paper).surface, mdLight.surface, reason: paper);
        expect(at(tester, paper).primary, mdLight.primary, reason: paper);
      }
    });

    testWidgets('a group\'s own colour, and a tap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(
          MdBand(
            color: MdAccent.pink.color,
            onTap: () => taps++,
            child: const Text('المجموعة'),
          ),
        ),
      );
      expect(at(tester, 'المجموعة').surface, MdAccent.pink.color);
      await tester.tap(find.text('المجموعة'));
      expect(taps, 1);
    });

    testWidgets('MdBlock: dark words on the money colour, a state, a tap', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(
          MdBlock(
            section: MdSection.money,
            label: 'المتبقي',
            value: const Text('300 ج.م'),
            note: 'آخر موعد: 5 يناير',
            trailing: const MdPill(label: 'متأخر', tone: MdPillTone.warn),
            below: const SizedBox(key: Key('bar'), height: 9),
            onTap: () => taps++,
          ),
        ),
      );
      for (final text in ['المتبقي', '300 ج.م', 'آخر موعد: 5 يناير']) {
        expect(at(tester, text).text, MdSection.money.on, reason: text);
      }
      // A state keeps its own colours on any block.
      expect(
        tester.widget<Text>(find.text('متأخر')).style!.color,
        mdLight.warn,
      );
      expect(find.byKey(const Key('bar')), findsOneWidget);
      await tester.tap(find.text('300 ج.م'));
      expect(taps, 1);
    });

    testWidgets('two blocks side by side end at the same line', (tester) async {
      Widget block(String key, String note) => Expanded(
        child: MdBlock(
          stretch: true,
          label: key,
          value: const Text('7 من 8'),
          note: note,
          below: SizedBox(key: Key(key), height: 9),
        ),
      );
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 300,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  block('الحضور', 'كله'),
                  block('الواجب', '2 ماتسلّمش، 1 ماتعملش، 1 متأخر، 3 ناقص'),
                ],
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getBottomLeft(find.byKey(const Key('الحضور'))).dy,
        tester.getBottomLeft(find.byKey(const Key('الواجب'))).dy,
      );
    });

    testWidgets('MdStrip shares the width, and scrolls when it has to', (
      tester,
    ) async {
      final taps = <String>[];
      Widget strip(int n) => _wrap(
        SizedBox(
          width: 360,
          child: MdStrip(
            items: [
              for (var i = 0; i < n; i++)
                MdStripItem(
                  top: '$i',
                  label: 'حصة $i',
                  color: MdSection.people.color,
                  onTap: () => taps.add('$i'),
                ),
            ],
          ),
        ),
      );
      await tester.pumpWidget(strip(3));
      await tester.pumpAndSettle();
      expect(find.byType(SingleChildScrollView), findsNothing);
      expect(tester.getSize(find.byType(MdStripBlock).first).width, 120);
      await tester.tap(find.text('حصة 1'));
      expect(taps, ['1']);

      await tester.pumpWidget(strip(6));
      await tester.pumpAndSettle();
      expect(find.byType(SingleChildScrollView), findsOneWidget);
    });
  });

  group('MdAppBar', () {
    testWidgets('a way back only where there is one, in the page\'s colour', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: MdTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              appBar: const MdAppBar(
                title: 'الحسابات',
                section: MdSection.money,
                large: true,
              ),
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => const Scaffold(
                      appBar: MdAppBar(
                        title: 'المتأخرات',
                        section: MdSection.money,
                      ),
                    ),
                  ),
                ),
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(MdHeaderButton), findsNothing);
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
        MdSection.money.color,
      );
      await tester.tap(find.text('افتح'));
      await tester.pumpAndSettle();
      expect(find.text('المتأخرات'), findsOneWidget);
      await tester.tap(find.byType(MdHeaderButton));
      await tester.pumpAndSettle();
      expect(find.text('الحسابات'), findsOneWidget);
    });

    testWidgets('ink is a shade above the page in the dark theme', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: MdTheme.dark(),
          home: const Scaffold(appBar: MdAppBar(title: 'الإعدادات')),
        ),
      );
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(bar.backgroundColor, mdDark.outline);
      expect(bar.backgroundColor, isNot(mdDark.bg));
    });
  });

  testWidgets('MdSearchField says what is typed, and clears in one tap', (
    tester,
  ) async {
    final said = <String>[];
    await tester.pumpWidget(
      _wrap(MdSearchField(hint: 'الاسم أو الموبايل', onChanged: said.add)),
    );
    expect(find.byKey(const Key('clearSearch')), findsNothing);
    await tester.enterText(find.byType(TextField), 'أحمد');
    await tester.pump();
    await tester.tap(find.byKey(const Key('clearSearch')));
    await tester.pump();
    expect(said, ['أحمد', '']);
    expect(find.byKey(const Key('clearSearch')), findsNothing);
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
    testWidgets('MdEmptyState shows the mark, or the icon of its section', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(const MdEmptyState(title: 'مفيش طلاب لسه')),
      );
      expect(tester.getSize(find.byType(MdMark)), const Size.square(72));
      await tester.pumpWidget(
        _wrap(
          const MdEmptyState(
            title: 'مفيش فواتير',
            icon: Icons.receipt_long_outlined,
            section: MdSection.money,
          ),
        ),
      );
      expect(find.byType(MdMark), findsNothing);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.receipt_long_outlined)).color,
        MdSection.money.on,
      );
    });

    test('MdMark draws the geometry of packages/brand', () {
      final src = File('../brand/src/geometry.ts').readAsStringSync();
      expect(
        src,
        contains(
          'ring: { cx: 60, cy: 47, r: 16.75 }, '
          'line: { x0: 60, x1: 14, y: 63.75 }, width: 14.5',
        ),
      );
      expect(src, contains('r: 22.5'));
      final own = File('lib/src/widgets/md_mark.dart').readAsStringSync();
      expect(own, contains('ring = (cx: 60.0, cy: 47.0, r: 16.75)'));
      expect(own, contains('line = (x0: 60.0, x1: 14.0, y: 63.75)'));
      expect(own, contains('stroke = 14.5'));
      expect(own, contains('tileRadius = 22.5'));
    });

    testWidgets('MdRollingText rolls to a new value and ends as plain text', (
      tester,
    ) async {
      Color ink() => tester.widget<Text>(find.byType(Text)).style!.color!;
      const style = TextStyle(color: Color(0xFF111917), fontSize: 30);
      await tester.pumpWidget(
        _wrap(const MdRollingText('48,250 ج', style: style)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('48,250 ج'), findsOneWidget);
      expect(ink().a, 0, reason: 'the painted digits are rolling');
      await tester.pumpAndSettle();
      expect(ink().a, 1);

      await tester.pumpWidget(
        _wrap(const MdRollingText('48,400 ج', style: style)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('48,400 ج'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('MdRollingText does not move when motion is reduced', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: MdRollingText('120'),
          ),
        ),
      );
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('MdStatCard shows its value, badge, parts and footer', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          MdStatCard(
            caption: 'تحصيل ديسمبر',
            value: '48,250 ج',
            badge: '82%',
            segments: [
              (value: 112, color: mdLight.ok),
              (value: 12, color: mdLight.cautionFill),
              (value: 0, color: mdLight.warnFill),
            ],
            footerStart: '18 فاتورة متأخرة',
            footerEnd: '10,600 ج متبقي',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MdRollingText, '48,250 ج'), findsOneWidget);
      expect(find.text('82%'), findsOneWidget);
      expect(find.text('10,600 ج متبقي'), findsOneWidget);
      expect(find.byType(MdStackedBar), findsOneWidget);
    });

    testWidgets('MdCard with a fill themes what is inside it', (tester) async {
      late MdColors inside;
      await tester.pumpWidget(
        _wrap(
          MdCard(
            fill: MdAccent.blue.color,
            child: Builder(
              builder: (context) {
                inside = MdColors.of(context);
                return const Text('الحصة الجاية');
              },
            ),
          ),
        ),
      );
      expect(inside.surface, MdAccent.blue.color);
      expect(inside.text, const Color(0xFFFFFFFF));
      // The main button turns round: paper, with the card's colour on it.
      expect(inside.primary, MdPalette.paper);
      expect(inside.onPrimary, MdAccent.blue.color);
    });

    test('MdAvatar takes the first letter, skipping a title', () {
      expect(MdAvatar.initial('يوسف أحمد'), 'ي');
      expect(MdAvatar.initial('أ/ محمود حسن'), 'م');
      expect(MdAvatar.initial('أ. سامي'), 'س');
      expect(MdAvatar.initial('د.هالة'), 'ه');
      expect(MdAvatar.initial('مستر أحمد'), 'م');
      expect(MdAvatar.initial('أ'), 'أ');
      expect(MdAvatar.initial('  '), '؟');
    });

    testWidgets('a number and its hint stand where a name does', (
      tester,
    ) async {
      final typed = TextEditingController();
      addTearDown(typed.dispose);
      await tester.pumpWidget(
        _wrap(
          Column(
            children: [
              const MdTextField(label: 'اسم الطالب', hint: 'سلمى'),
              MdTextField(
                label: 'موبايل ولي الأمر',
                hint: '010',
                controller: typed,
                textDirection: TextDirection.ltr,
              ),
            ],
          ),
        ),
      );
      double rightOf(String text) {
        final p = tester.renderObject<RenderParagraph>(find.text(text));
        final boxes = p.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: text.length),
        );
        return p.localToGlobal(Offset(boxes.last.right, 0)).dx;
      }

      expect(rightOf('010'), moreOrLessEquals(rightOf('سلمى'), epsilon: 1));

      await tester.enterText(find.byType(TextField).last, '01012345678');
      await tester.pump();
      final written = tester
          .state<EditableTextState>(find.byType(EditableText).last)
          .renderEditable;
      final end = written.localToGlobal(
        written.getLocalRectForCaret(const TextPosition(offset: 11)).topLeft,
      );
      expect(end.dx, moreOrLessEquals(rightOf('سلمى'), epsilon: 4));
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

  group('MdColumnChart', () {
    testWidgets('a long name takes two lines and the bars share a base line', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 200,
            child: MdColumnChart(
              color: MdAccent.violet.color,
              columns: const [
                (label: 'مراجعة', fraction: 0.5, value: '50'),
                (label: 'امتحان الشهر', fraction: 1, value: '100'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final short = tester.getRect(find.text('مراجعة'));
      final long = tester.getRect(find.text('امتحان الشهر'));
      expect(long.height, short.height * 2);
      expect(long.top, short.top);

      final bars = find.byType(TweenAnimationBuilder<double>);
      final half = tester.getRect(bars.at(0));
      final full = tester.getRect(bars.at(1));
      expect(half.bottom, full.bottom);
      expect(full.height, 120);
      expect(half.height, 60);
    });
  });

  testWidgets('a screen reader hears what a field is for, and finds a button '
      'inside a band', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: MdTheme.light(),
        home: Scaffold(
          body: Column(
            children: [
              MdTextField(
                label: 'الاسم',
                controller: TextEditingController(text: 'سامي'),
              ),
              MdBand(
                onTap: () {},
                child: Column(
                  children: [
                    const Text('5:00'),
                    MdButton(label: 'ابدأ', onPressed: () {}),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final field = tester.getSemantics(find.byType(TextField));
    expect(field.label, 'الاسم');
    expect(field.value, 'سامي');
    // The line above it is read as well: before Android 9 a box cannot say its name.
    expect(find.bySemanticsLabel('الاسم'), findsNWidgets(2));
    final button = tester.getSemantics(find.byType(MdButton));
    expect(button.label, 'ابدأ');
    expect(button.parent!.label, '5:00');
    handle.dispose();
  });
}
