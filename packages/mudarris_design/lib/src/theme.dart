import 'package:flutter/material.dart';

import 'md_colors.dart';
import 'motion.dart';
import 'tokens.g.dart';

/// Light and dark Material 3 themes built from the generated tokens.
///
/// Pass [MdAccent] to brand a theme for one teacher: it overrides
/// `colorScheme.secondary` and `MdColors.accent`/`onAccent`; green stays
/// the primary colour.
abstract final class MdTheme {
  /// The UI family, package-qualified (`packages/mudarris_design/...`) so it
  /// resolves in consumer apps, where this package's fonts are registered.
  static final _uiFont = MdType.body.fontFamily;
  static const _buttonHeight = 54.0;
  static const _focusWidth = 2.0;

  static ThemeData light({MdAccent? accent}) =>
      _build(Brightness.light, mdLight, accent);

  static ThemeData dark({MdAccent? accent}) =>
      _build(Brightness.dark, mdDark, accent);

  static ThemeData _build(
    Brightness brightness,
    MdColorSet c,
    MdAccent? accent,
  ) {
    final colors = MdColors.fromSet(c, accent: accent);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: c.primary,
      onPrimary: c.onPrimary,
      secondary: colors.accent,
      onSecondary: colors.onAccent,
      error: c.warn,
      onError: c.surface,
      errorContainer: c.warnSoft,
      onErrorContainer: c.warn,
      surface: c.surface,
      onSurface: c.text,
      onSurfaceVariant: c.textMuted,
      surfaceContainerLowest: c.surface,
      surfaceContainerLow: c.surface,
      surfaceContainer: c.surfaceRaised,
      surfaceContainerHigh: c.surfaceRaised,
      surfaceContainerHighest: c.surfaceSunken,
      outline: c.outline,
      outlineVariant: c.hairline,
      inverseSurface: c.surfaceInverse,
      onInverseSurface: c.onSurfaceInverse,
      scrim: c.scrim,
      shadow: c.scrim,
      surfaceTint: Colors.transparent,
    );

    // Arabic needs letterSpacing 0 (ruling P0-LS): Material's geometry adds
    // 0.1–0.5 to unset slots, which opens gaps in cursive joins. Slots not
    // built from MdType only pin the spacing and keep Material's metrics.
    const arabicSpacing = TextStyle(letterSpacing: 0);
    final textTheme = TextTheme(
      displayLarge: MdType.displayXl.copyWith(color: c.text),
      displayMedium: arabicSpacing,
      displaySmall: arabicSpacing,
      headlineLarge: arabicSpacing,
      headlineMedium: MdType.displayL.copyWith(color: c.text),
      headlineSmall: arabicSpacing,
      titleLarge: MdType.titleL.copyWith(color: c.text),
      titleMedium: MdType.titleM.copyWith(color: c.text),
      titleSmall: arabicSpacing,
      bodyLarge: MdType.bodyL.copyWith(color: c.text),
      bodyMedium: MdType.body.copyWith(color: c.text),
      bodySmall: MdType.bodyS.copyWith(color: c.text),
      labelLarge: arabicSpacing,
      labelMedium: arabicSpacing,
      labelSmall: MdType.label.copyWith(color: c.text),
    );

    OutlineInputBorder inputBorder(Color color, [double width = 1.5]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(MdRadius.lg),
          borderSide: BorderSide(color: color, width: width),
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: _uiFont,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.bg,
      textTheme: textTheme,
      dividerTheme: DividerThemeData(color: c.hairline, thickness: 1, space: 1),
      cardTheme: CardThemeData(
        color: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MdRadius.paper),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        hintStyle: MdType.body.copyWith(color: c.textMuted),
        labelStyle: MdType.body.copyWith(color: c.textMuted),
        border: inputBorder(c.outline),
        enabledBorder: inputBorder(c.outline),
        disabledBorder: inputBorder(c.hairline),
        focusedBorder: inputBorder(c.focus, _focusWidth),
        errorBorder: inputBorder(c.warn),
        focusedErrorBorder: inputBorder(c.warn, _focusWidth),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.primary,
          foregroundColor: c.onPrimary,
          minimumSize: const Size(64, _buttonHeight),
          textStyle: MdType.titleM,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MdRadius.lg),
          ),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.bg,
        foregroundColor: c.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: MdType.headline.copyWith(color: c.text),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.text,
          minimumSize: const Size(64, _buttonHeight),
          textStyle: MdType.titleM,
          side: BorderSide(color: c.outline, width: 1.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MdRadius.lg),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.primaryText,
          textStyle: MdType.bodyStrong,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: c.textMuted),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.surface,
        selectedColor: c.primarySoft,
        disabledColor: c.surfaceSunken,
        checkmarkColor: c.primaryText,
        labelStyle: MdType.bodyS.copyWith(color: c.text),
        secondaryLabelStyle: MdType.bodyS.copyWith(color: c.primaryText),
        side: WidgetStateBorderSide.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.selected)
                ? c.primary
                : c.hairline,
          ),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MdRadius.lg),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: c.primary,
        foregroundColor: c.onPrimary,
        elevation: 6,
        focusElevation: 6,
        hoverElevation: 6,
        highlightElevation: 8,
        extendedTextStyle: MdType.titleM,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surfaceRaised,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: c.scrim,
        dragHandleColor: c.outline,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(MdRadius.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        // «تم الحفظ» and its button fit on one line of any phone.
        actionOverflowThreshold: 0.5,
        backgroundColor: c.surfaceInverse,
        contentTextStyle: MdType.bodyStrong.copyWith(color: c.onSurfaceInverse),
        actionTextColor: brightness == Brightness.light
            ? MdPalette.greenLight
            : MdPalette.green,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.primary),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: MdPageTransitions(),
          TargetPlatform.fuchsia: MdPageTransitions(),
          TargetPlatform.linux: MdPageTransitions(),
          TargetPlatform.macOS: MdPageTransitions(),
          TargetPlatform.windows: MdPageTransitions(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      extensions: <ThemeExtension<dynamic>>[colors],
    );
  }
}
