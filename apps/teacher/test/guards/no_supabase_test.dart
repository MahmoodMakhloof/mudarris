// Global Constraints: no Supabase anywhere in the teacher app.
// Ruling P3-4: scan lib/, assets/, test/ (minus test/guards/), the pubspec and
// lock file, android/app/src/ and android/*.gradle*; never .dart_tool/ or
// build/. The needle is built at runtime so this file never matches itself.
import 'package:flutter_test/flutter_test.dart';

import 'scan.dart';

final _needle = RegExp('supa' 'base', caseSensitive: false);

void main() {
  test('the teacher app has no Supabase reference', () {
    final files = walk(
      dirs: ['lib', 'assets', 'test', 'android'],
      files: ['pubspec.yaml', 'pubspec.lock'],
      where: (p) =>
          !p.startsWith('test/guards/') &&
          (!p.startsWith('android/') ||
              p.startsWith('android/app/src/') ||
              RegExp(r'^android/[^/]*\.gradle').hasMatch(p) ||
              p == 'android/gradle.properties'),
    );
    final paths = files.map((f) => f.path.replaceAll(r'\', '/')).toSet();
    expect(paths, containsAll(['pubspec.yaml', 'pubspec.lock', 'lib/app/env.dart']));
    expect(paths, contains('android/settings.gradle.kts'));
    expect(paths, contains('android/app/src/main/AndroidManifest.xml'));
    expect(paths.where((p) => p.startsWith('test/guards/')), isEmpty);

    expect(hits(files, _needle), isEmpty);
  });

  test('the needle matches any case', () {
    for (final s in ['SUPA' 'BASE_URL', 'package:supa' 'base_flutter', 'Supa' 'Base']) {
      expect(_needle.hasMatch(s), isTrue, reason: s);
    }
    expect(_needle.hasMatch('database'), isFalse);
  });
}
