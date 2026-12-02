import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('both brand families are bundled with exactly the token weights',
      () async {
    final manifest = jsonDecode(
      await rootBundle.loadString('FontManifest.json'),
    ) as List<dynamic>;
    final families = {
      for (final f in manifest.cast<Map<String, dynamic>>())
        f['family'] as String: [
          for (final font in (f['fonts'] as List<dynamic>)
              .cast<Map<String, dynamic>>())
            font['weight'] as int?,
        ],
    };
    // Weights come from tokens.json `font.*.weights` (family name minus spaces).
    final tokens = jsonDecode(File('../tokens/tokens.json').readAsStringSync())
        as Map<String, dynamic>;
    final fonts = (tokens['font'] as Map<String, dynamic>)
        .values
        .cast<Map<String, dynamic>>();
    expect(fonts, hasLength(2));
    for (final f in fonts) {
      final family = (f['family'] as String).replaceAll(' ', '');
      expect(
        families[family],
        (f['weights'] as List<dynamic>).cast<int>(),
        reason: family,
      );
    }
    expect(families.keys, containsAll(['ElMessiri', 'IBMPlexSansArabic']));

    for (final path in [
      'fonts/ElMessiri-SemiBold.ttf',
      'fonts/ElMessiri-Bold.ttf',
      'fonts/IBMPlexSansArabic-Light.ttf',
      'fonts/IBMPlexSansArabic-Regular.ttf',
      'fonts/IBMPlexSansArabic-Medium.ttf',
      'fonts/IBMPlexSansArabic-SemiBold.ttf',
      'fonts/IBMPlexSansArabic-Bold.ttf',
    ]) {
      final data = await rootBundle.load(path);
      expect(data.lengthInBytes, greaterThan(10000), reason: path);
    }
  });
}
