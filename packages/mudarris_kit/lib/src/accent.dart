import 'package:mudarris_design/mudarris_design.dart';

final _hex = RegExp(r'^#([0-9a-fA-F]{6})$');

/// The teacher accent from a branding value (`teacher_profiles` branding).
///
/// - An [MdAccent] name (`sapphire`) returns that accent.
/// - A `#RRGGBB` colour returns the nearest [MdAccent] by RGB distance, so a
///   free colour never escapes Phase 0's contrast-checked accent set.
/// - Surrounding whitespace is ignored; hex digits may be either case
///   (the API's `ACCENT_HEX` sends uppercase).
/// - `null` or anything else returns `null`, which means champagne.
///
/// Ruling P0-ACCENT: use the result as a fill only (`MdTheme(accent:)`,
/// `MdColors.accent` with `onAccent` on top), never as text or a border on
/// the dark background.
MdAccent? accentFromBranding(String? value) {
  if (value == null) return null;
  value = value.trim();
  for (final a in MdAccent.values) {
    if (a.name == value) return a;
  }
  final m = _hex.firstMatch(value);
  if (m == null) return null;
  final rgb = int.parse(m.group(1)!, radix: 16);
  final r = (rgb >> 16) & 0xFF, g = (rgb >> 8) & 0xFF, b = rgb & 0xFF;

  MdAccent? best;
  var bestD = 1 << 30;
  for (final a in MdAccent.values) {
    final c = a.color.toARGB32();
    final dr = ((c >> 16) & 0xFF) - r;
    final dg = ((c >> 8) & 0xFF) - g;
    final db = (c & 0xFF) - b;
    final d = dr * dr + dg * dg + db * db;
    if (d < bestD) {
      bestD = d;
      best = a;
    }
  }
  return best;
}
