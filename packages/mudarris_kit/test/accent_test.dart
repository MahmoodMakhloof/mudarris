import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

/// ACCENT_HEX from apps/api/src/settings/accents.ts (phase5-web), the hex
/// the Family API sends as `branding.accentColor`.
const _apiAccentHex = {
  'champagne': '#C9A45C',
  'sapphire': '#2B4C8C',
  'emerald': '#1F6B52',
  'ruby': '#9E2B3A',
  'amethyst': '#5B3F8C',
  'teal': '#1D6F78',
  'copper': '#A8613A',
  'graphite': '#3A3A3F',
};

void main() {
  group('accentFromBranding', () {
    test('an accent name returns that accent', () {
      expect(accentFromBranding('sapphire'), MdAccent.sapphire);
      for (final a in MdAccent.values) {
        expect(accentFromBranding(a.name), a);
      }
    });

    test('a #RRGGBB value returns the nearest accent', () {
      expect(accentFromBranding('#2B4C8D'), MdAccent.sapphire);
      expect(accentFromBranding('#2b4c8d'), MdAccent.sapphire);
      expect(accentFromBranding('#C9A45C'), MdAccent.champagne);
      expect(accentFromBranding('#A00000'), MdAccent.ruby);
      expect(accentFromBranding('#000000'), MdAccent.graphite);
    });

    test('every accent colour maps back to itself', () {
      for (final a in MdAccent.values) {
        final hex = (a.color.toARGB32() & 0xFFFFFF)
            .toRadixString(16)
            .padLeft(6, '0');
        expect(accentFromBranding('#$hex'), a, reason: hex);
      }
    });

    test('the API ACCENT_HEX values map to their accent, any case', () {
      expect(_apiAccentHex.keys, MdAccent.values.map((a) => a.name));
      _apiAccentHex.forEach((name, hex) {
        final want = MdAccent.values.byName(name);
        expect(accentFromBranding(hex), want, reason: hex);
        expect(accentFromBranding(hex.toLowerCase()), want, reason: hex);
      });
    });

    test('surrounding whitespace is trimmed', () {
      expect(accentFromBranding(' sapphire\n'), MdAccent.sapphire);
      expect(accentFromBranding('  #2B4C8C '), MdAccent.sapphire);
    });

    test('null or anything else returns null (champagne default)', () {
      for (final bad in [
        null,
        '',
        'bogus',
        'Sapphire ',
        '#FFF',
        '2B4C8D',
        '#GGGGGG',
        '#2B4C8D00',
      ]) {
        expect(accentFromBranding(bad), isNull, reason: '$bad');
      }
    });
  });
}
