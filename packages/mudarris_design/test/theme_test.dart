import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';

void main() {
  group('MdTheme', () {
    test('light scaffold is ivory', () {
      expect(MdTheme.light().scaffoldBackgroundColor, const Color(0xFFFAF7F0));
    });

    test('dark scaffold is onyx', () {
      expect(MdTheme.dark().scaffoldBackgroundColor, const Color(0xFF0A0A0B));
    });

    test('light primary is the solid gold', () {
      expect(MdTheme.light().colorScheme.primary, const Color(0xFFC9A45C));
    });

    test('accent overrides MdColors.accent but gold stays primary', () {
      final theme = MdTheme.light(accent: MdAccent.sapphire);
      expect(theme.extension<MdColors>()!.accent, const Color(0xFF2B4C8C));
      expect(theme.extension<MdColors>()!.onAccent, const Color(0xFFFFFFFF));
      expect(theme.colorScheme.secondary, const Color(0xFF2B4C8C));
      expect(theme.colorScheme.primary, const Color(0xFFC9A45C));
    });

    // Final review C1: fonts declared in this package's pubspec register in
    // consumer apps as `packages/mudarris_design/<Family>`; bare names fall
    // back to the platform font in the Teacher and Family apps.
    const display = 'packages/mudarris_design/ElMessiri';
    const ui = 'packages/mudarris_design/IBMPlexSansArabic';

    test('MdType families are package-qualified', () {
      expect(MdType.body.fontFamily, ui);
      expect(MdType.displayXl.fontFamily, display);
      expect(MdType.label.fontFamily, ui);
    });

    test(
      'display text uses El Messiri, body and labels IBM Plex Sans Arabic',
      () {
        for (final theme in [MdTheme.light(), MdTheme.dark()]) {
          final t = theme.textTheme;
          expect(t.displayLarge!.fontFamily, display);
          expect(t.bodyMedium!.fontFamily, ui);
          // labelLarge is not built from MdType: it inherits ThemeData.fontFamily.
          expect(t.labelLarge!.fontFamily, ui);
          expect(theme.primaryTextTheme.labelLarge!.fontFamily, ui);
        }
      },
    );

    test('material 3 and colour scheme mapping', () {
      for (final (theme, c) in [
        (MdTheme.light(), mdLight),
        (MdTheme.dark(), mdDark),
      ]) {
        expect(theme.useMaterial3, isTrue);
        expect(theme.colorScheme.onPrimary, c.onGold);
        expect(theme.colorScheme.surface, c.surface);
        expect(theme.colorScheme.onSurface, c.text);
        expect(theme.colorScheme.outlineVariant, c.hairline);
        expect(theme.colorScheme.error, c.warn);
        expect(theme.extension<MdColors>()!.bg, c.bg);
      }
      expect(MdTheme.dark().brightness, Brightness.dark);
    });

    test('card, input and filled button shapes follow tokens', () {
      final theme = MdTheme.light();
      final card = theme.cardTheme.shape! as RoundedRectangleBorder;
      expect(card.borderRadius, BorderRadius.circular(MdRadius.lg));
      expect(card.side, const BorderSide(color: Color(0xFFECE6DA)));
      expect(theme.cardTheme.elevation, 0);

      final input = theme.inputDecorationTheme;
      final enabled = input.enabledBorder! as OutlineInputBorder;
      final focused = input.focusedBorder! as OutlineInputBorder;
      expect(enabled.borderRadius, BorderRadius.circular(MdRadius.md));
      expect(enabled.borderSide.color, const Color(0xFFECE6DA));
      expect(focused.borderSide.width, 1.5);

      final style = theme.filledButtonTheme.style!;
      expect(style.backgroundColor!.resolve({}), const Color(0xFFC9A45C));
      expect(style.foregroundColor!.resolve({}), mdLight.onGold);
      expect(style.minimumSize!.resolve({})!.height, 48);
      final shape = style.shape!.resolve({})! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(MdRadius.md));
    });
  });

  group('MdColors', () {
    test('lerp at t=1 returns the target', () {
      final a = MdColors.fromSet(mdLight);
      final b = MdColors.fromSet(mdDark, accent: MdAccent.ruby);
      final r = a.lerp(b, 1);
      expect(r.bg, b.bg);
      expect(r.text, b.text);
      expect(r.gold, b.gold);
      expect(r.accent, b.accent);
      expect(r.onAccent, b.onAccent);
      expect(r.scrim, b.scrim);
    });

    testWidgets('MdColors.of reads the theme extension', (tester) async {
      late MdColors found;
      await tester.pumpWidget(
        MaterialApp(
          theme: MdTheme.dark(),
          home: Builder(
            builder: (context) {
              found = MdColors.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(found.bg, mdDark.bg);
    });
  });

  group('letterSpacing 0 for Arabic (ruling P0-LS)', () {
    for (final entry in {
      'light': MdTheme.light,
      'dark': MdTheme.dark,
    }.entries) {
      testWidgets('${entry.key}: DefaultTextStyle and every textTheme slot', (
        tester,
      ) async {
        late TextStyle inherited;
        late TextTheme textTheme;
        late TextStyle buttonText;
        await tester.pumpWidget(
          MaterialApp(
            theme: entry.value(),
            home: Material(
              child: Builder(
                builder: (context) {
                  inherited = DefaultTextStyle.of(context).style;
                  textTheme = Theme.of(context).textTheme;
                  buttonText = Theme.of(context)
                      .filledButtonTheme
                      .style!
                      .textStyle!
                      .resolve(<WidgetState>{})!;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        expect(inherited.letterSpacing, 0);
        final slots = <String, TextStyle?>{
          'displayLarge': textTheme.displayLarge,
          'displayMedium': textTheme.displayMedium,
          'displaySmall': textTheme.displaySmall,
          'headlineLarge': textTheme.headlineLarge,
          'headlineMedium': textTheme.headlineMedium,
          'headlineSmall': textTheme.headlineSmall,
          'titleLarge': textTheme.titleLarge,
          'titleMedium': textTheme.titleMedium,
          'titleSmall': textTheme.titleSmall,
          'bodyLarge': textTheme.bodyLarge,
          'bodyMedium': textTheme.bodyMedium,
          'bodySmall': textTheme.bodySmall,
          'labelLarge': textTheme.labelLarge,
          'labelMedium': textTheme.labelMedium,
          'labelSmall': textTheme.labelSmall,
        };
        for (final slot in slots.entries) {
          expect(slot.value!.letterSpacing, 0, reason: slot.key);
        }
        expect(buttonText.letterSpacing, 0);
      });
    }

    test('every MdType token has letterSpacing 0', () {
      for (final style in [
        MdType.displayXl,
        MdType.displayL,
        MdType.titleL,
        MdType.titleM,
        MdType.bodyL,
        MdType.body,
        MdType.bodyStrong,
        MdType.bodyS,
        MdType.caption,
        MdType.label,
      ]) {
        expect(style.letterSpacing, 0);
      }
    });
  });
}
