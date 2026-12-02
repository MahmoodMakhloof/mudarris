import 'dart:convert';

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
    expect(families['ElMessiri'], [600, 700]);
    expect(families['IBMPlexSansArabic'], [300, 400, 500, 600, 700]);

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
