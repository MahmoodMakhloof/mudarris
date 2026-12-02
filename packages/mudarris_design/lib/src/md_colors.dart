import 'package:flutter/material.dart';

import 'tokens.g.dart';

/// Semantic colours for the current brightness, exposed as a
/// [ThemeExtension] so widgets never hard-code light or dark values.
///
/// Wraps the generated [MdColorSet] and adds the teacher [accent] pair, which
/// the Family app overrides per teacher (spec §8b). Gold stays the primary.
@immutable
class MdColors extends ThemeExtension<MdColors> {
  const MdColors({
    required this.set,
    required this.accent,
    required this.onAccent,
  });

  /// Builds colours from a generated set. Without [accent], the accent pair
  /// falls back to the set's gold / onGold.
  factory MdColors.fromSet(MdColorSet set, {MdAccent? accent}) => MdColors(
        set: set,
        accent: accent?.color ?? set.gold,
        onAccent: accent?.on ?? set.onGold,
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
  Color get surfaceInverse => set.surfaceInverse;
  Color get onSurfaceInverse => set.onSurfaceInverse;
  Color get text => set.text;
  Color get textMuted => set.textMuted;
  Color get hairline => set.hairline;
  Color get gold => set.gold;
  Color get goldText => set.goldText;
  Color get onGold => set.onGold;
  Color get ok => set.ok;
  Color get okSoft => set.okSoft;
  Color get warn => set.warn;
  Color get warnSoft => set.warnSoft;
  Color get focus => set.focus;
  Color get scrim => set.scrim;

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
    final a = set;
    final b = other.set;
    Color l(Color x, Color y) => Color.lerp(x, y, t)!;
    return MdColors(
      set: MdColorSet(
        bg: l(a.bg, b.bg),
        surface: l(a.surface, b.surface),
        surfaceRaised: l(a.surfaceRaised, b.surfaceRaised),
        surfaceInverse: l(a.surfaceInverse, b.surfaceInverse),
        onSurfaceInverse: l(a.onSurfaceInverse, b.onSurfaceInverse),
        text: l(a.text, b.text),
        textMuted: l(a.textMuted, b.textMuted),
        hairline: l(a.hairline, b.hairline),
        gold: l(a.gold, b.gold),
        goldText: l(a.goldText, b.goldText),
        onGold: l(a.onGold, b.onGold),
        ok: l(a.ok, b.ok),
        okSoft: l(a.okSoft, b.okSoft),
        warn: l(a.warn, b.warn),
        warnSoft: l(a.warnSoft, b.warnSoft),
        focus: l(a.focus, b.focus),
        scrim: l(a.scrim, b.scrim),
      ),
      accent: l(accent, other.accent),
      onAccent: l(onAccent, other.onAccent),
    );
  }
}
