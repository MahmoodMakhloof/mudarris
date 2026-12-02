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

    test('display text uses El Messiri, body uses IBM Plex Sans Arabic', () {
      final t = MdTheme.light().textTheme;
      expect(t.displayLarge!.fontFamily, 'ElMessiri');
      expect(t.bodyMedium!.fontFamily, 'IBMPlexSansArabic');
    });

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
}
