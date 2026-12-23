import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_kit/mudarris_kit.dart';

/// ACCENT_HEX from apps/api/src/settings/accents.ts (phase5-web), the hex
/// the Family API sends as `branding.accentColor`.
const _apiAccentHex = {
  'green': '#0B7A5C',
  'blue': '#255FCF',
  'cyan': '#097995',
  'violet': '#6F49C6',
  'pink': '#BC2C74',
  'orange': '#BF540C',
  'brown': '#805A32',
  'navy': '#1F3D69',
  'slate': '#4A5E69',
};

void main() {
  group('accentFromBranding', () {
    test('an accent name returns that accent', () {
      expect(accentFromBranding('blue'), MdAccent.blue);
      for (final a in MdAccent.values) {
        expect(accentFromBranding(a.name), a);
      }
    });

    test('a #RRGGBB value returns the nearest accent', () {
      expect(accentFromBranding('#255FD0'), MdAccent.blue);
      expect(accentFromBranding('#255fd0'), MdAccent.blue);
      expect(accentFromBranding('#0C7A5C'), MdAccent.green);
      expect(accentFromBranding('#C02060'), MdAccent.pink);
      expect(accentFromBranding('#000000'), MdAccent.navy);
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
      expect(accentFromBranding(' blue\n'), MdAccent.blue);
      expect(accentFromBranding('  #255FCF '), MdAccent.blue);
    });

    test('null or anything else returns null (brand green default)', () {
      for (final bad in [
        null,
        '',
        'bogus',
        'Blue ',
        '#FFF',
        '2B4C8D',
        '#GGGGGG',
        '#2B4C8D00',
      ]) {
        expect(accentFromBranding(bad), isNull, reason: '$bad');
      }
    });
  });

  test('names from before the rebrand still map to a colour', () {
    expect(accentFromBranding('champagne'), MdAccent.green);
    expect(accentFromBranding('sapphire'), MdAccent.blue);
    expect(accentFromBranding('copper'), MdAccent.orange);
  });

  group('groupAccent', () {
    test('never gives the green of a state', () {
      expect(groupAccents, isNot(contains(MdAccent.green)));
      expect(groupAccent('#0B7A5C', 'g1'), isNot(MdAccent.green));
      for (var i = 0; i < 200; i++) {
        expect(groupAccent(null, 'group-$i'), isNot(MdAccent.green));
      }
    });
    test('a stored colour wins; none gives a steady colour per id', () {
      expect(groupAccent('#BF540C', 'g1'), MdAccent.orange);
      expect(groupAccent(null, 'g1'), groupAccent(null, 'g1'));
      expect({
        for (var i = 0; i < 60; i++) groupAccent(null, 'group-$i'),
      }, hasLength(greaterThan(5)));
    });
  });
}
