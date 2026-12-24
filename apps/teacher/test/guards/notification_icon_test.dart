import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android draws a notification's icon in one colour from its shape alone: the
/// launcher icon comes out as a white square.
void main() {
  test(
    'notifications use the one-colour mark, as the brand package draws it',
    () {
      for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        expect(
          File(
            'android/app/src/main/res/drawable-$density/ic_stat_mudarris.png',
          ).readAsBytesSync(),
          File(
            '../../packages/brand/assets/png/ic_stat_mudarris-$density.png',
          ).readAsBytesSync(),
          reason: density,
        );
      }
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      // Named there, it also survives the shrinking of a release build, which does
      // not see the names in the Dart code.
      expect(
        manifest,
        contains('com.google.firebase.messaging.default_notification_icon'),
      );
      for (final f in Directory('lib/platform').listSync().whereType<File>()) {
        expect(
          f.readAsStringSync(),
          isNot(contains('ic_launcher')),
          reason: f.path,
        );
      }
    },
  );
}
