import 'package:flutter/material.dart';

import 'tokens.g.dart';

/// Semantic colours for the current brightness, exposed as a
/// [ThemeExtension] so widgets never hard-code light or dark values.
///
/// Wraps the generated [MdColorSet] and adds the [accent] pair: the colour of
/// one teacher (Family app) or one group. Green stays the primary: it is the
/// brand, the main action and «done».
@immutable
class MdColors extends ThemeExtension<MdColors> {
  const MdColors({
    required this.set,
    required this.accent,
    required this.onAccent,
  });

  /// Builds colours from a generated set. Without [accent], the accent pair
  /// falls back to the set's primary / onPrimary.
  factory MdColors.fromSet(MdColorSet set, {MdAccent? accent}) => MdColors(
    set: set,
    accent: accent?.color ?? set.primary,
    onAccent: accent?.on ?? set.onPrimary,
  );

  /// The colours of the nearest [Theme]. Falls back to the generated light or
  /// dark set when the theme was not built by `MdTheme`.
  static MdColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<MdColors>() ??
        MdColors.fromSet(
          theme.brightness == Brightness.dark ? mdDark : mdLight,
        );
  }

  final MdColorSet set;
  final Color accent;
  final Color onAccent;

  Color get bg => set.bg;
  Color get surface => set.surface;
  Color get surfaceRaised => set.surfaceRaised;
  Color get surfaceSunken => set.surfaceSunken;
  Color get surfaceInverse => set.surfaceInverse;
  Color get onSurfaceInverse => set.onSurfaceInverse;
  Color get text => set.text;
  Color get textMuted => set.textMuted;
  Color get hairline => set.hairline;
  Color get outline => set.outline;
  Color get primary => set.primary;
  Color get primaryText => set.primaryText;
  Color get onPrimary => set.onPrimary;
  Color get primarySoft => set.primarySoft;
  Color get ok => set.ok;
  Color get okSoft => set.okSoft;
  Color get warn => set.warn;
  Color get warnFill => set.warnFill;
  Color get onWarnFill => set.onWarnFill;
  Color get warnSoft => set.warnSoft;
  Color get caution => set.caution;
  Color get cautionFill => set.cautionFill;
  Color get onCautionFill => set.onCautionFill;
  Color get cautionSoft => set.cautionSoft;
  Color get idle => set.idle;
  Color get attendance => set.attendance;
  Color get attendanceSoft => set.attendanceSoft;
  Color get money => set.money;
  Color get moneySoft => set.moneySoft;
  Color get exam => set.exam;
  Color get examSoft => set.examSoft;
  Color get homework => set.homework;
  Color get homeworkSoft => set.homeworkSoft;
  Color get message => set.message;
  Color get messageSoft => set.messageSoft;
  Color get info => set.info;
  Color get infoSoft => set.infoSoft;
  Color get focus => set.focus;
  Color get scrim => set.scrim;

  bool get isDark => bg.computeLuminance() < 0.2;

  /// The solid and the tint of a section of the app.
  (Color, Color) section(MdSection s) => switch (s) {
    MdSection.attendance => (attendance, attendanceSoft),
    MdSection.money => (money, moneySoft),
    MdSection.exam => (exam, examSoft),
    MdSection.homework => (homework, homeworkSoft),
    MdSection.message => (message, messageSoft),
    MdSection.info => (info, infoSoft),
  };

  /// A tint of [solid] (a group or teacher colour) for a tile behind an icon.
  Color tint(Color solid) =>
      Color.alphaBlend(solid.withValues(alpha: isDark ? 0.28 : 0.11), surface);

  /// [solid] as text or an icon on [surface] or on its own [tint]: a shade
  /// darker in light mode, much lighter in dark mode, so it always reads.
  Color ink(Color solid) => isDark
      ? Color.lerp(solid, const Color(0xFFFFFFFF), 0.62)!
      : Color.lerp(solid, const Color(0xFF000000), 0.12)!;

  /// These colours for content that sits on the solid [fill].
  MdColors onSolid(Color fill, Color on) => copyWith(
    set: set.copyWith(
      surface: fill,
      text: on,
      textMuted: on,
      hairline: on.withValues(alpha: 0.24),
      outline: on.withValues(alpha: 0.4),
    ),
  );

  @override
  MdColors copyWith({MdColorSet? set, Color? accent, Color? onAccent}) =>
      MdColors(
        set: set ?? this.set,
        accent: accent ?? this.accent,
        onAccent: onAccent ?? this.onAccent,
      );

  @override
  MdColors lerp(covariant ThemeExtension<MdColors>? other, double t) {
    if (other is! MdColors) return this;
    return MdColors(
      set: MdColorSet.lerp(set, other.set, t),
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
    );
  }
}

/// The parts of the app. Each keeps one colour everywhere: on its icon, its tab
/// and its charts. Never on a state, which is green, amber or red.
enum MdSection { attendance, money, exam, homework, message, info }
