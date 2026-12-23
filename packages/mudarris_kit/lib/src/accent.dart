import 'package:mudarris_design/mudarris_design.dart';

final _hex = RegExp(r'^#([0-9a-fA-F]{6})$');

/// The accent names from before the December 2026 rebrand. The server maps them
/// on upgrade; a phone may still hold one in its cache.
const _renamed = {
  'champagne': MdAccent.green,
  'sapphire': MdAccent.blue,
  'emerald': MdAccent.green,
  'ruby': MdAccent.pink,
  'amethyst': MdAccent.violet,
  'teal': MdAccent.cyan,
  'copper': MdAccent.orange,
  'graphite': MdAccent.slate,
};

/// The colours a group can take. Green is left out: with amber and red it
/// means a state (present, late, absent).
final List<MdAccent> groupAccents = List.unmodifiable(
  MdAccent.values.where((a) => a != MdAccent.green),
);

/// The accent of a group: its stored `#RRGGBB` [color], moved to the nearest of
/// [groupAccents], or a colour that stays the same for its [id] when none is
/// stored, so groups differ from the first day.
MdAccent groupAccent(String? color, String id) {
  final a = accentFromBranding(color, among: groupAccents);
  if (a != null) {
    // A green picked before the rebrand moves to its neighbour.
    return accentFromBranding(color) == MdAccent.green ? MdAccent.cyan : a;
  }
  final seed = id.codeUnits.fold<int>(7, (h, c) => (h * 31 + c) & 0x3FFFFFFF);
  return groupAccents[seed % groupAccents.length];
}

/// The teacher accent from a branding value (`teacher_profiles` branding).
///
/// - An [MdAccent] name (`blue`) returns that accent.
/// - A `#RRGGBB` colour returns the nearest [MdAccent] by RGB distance, so a
///   free colour never escapes Phase 0's contrast-checked accent set.
/// - Surrounding whitespace is ignored; hex digits may be either case
///   (the API's `ACCENT_HEX` sends uppercase).
/// - `null` or anything else returns `null`, which means the brand green.
///
/// Ruling P0-ACCENT: use the result as a fill only (`MdTheme(accent:)`,
/// `MdColors.accent` with `onAccent` on top), never as text or a border on
/// the dark background.
MdAccent? accentFromBranding(
  String? value, {
  List<MdAccent> among = MdAccent.values,
}) {
  if (value == null) return null;
  value = value.trim();
  for (final a in MdAccent.values) {
    if (a.name == value) return a;
  }
  if (_renamed[value] case final a?) return a;
  final m = _hex.firstMatch(value);
  if (m == null) return null;
  final rgb = int.parse(m.group(1)!, radix: 16);
  final r = (rgb >> 16) & 0xFF, g = (rgb >> 8) & 0xFF, b = rgb & 0xFF;

  MdAccent? best;
  var bestD = 1 << 30;
  for (final a in among) {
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
