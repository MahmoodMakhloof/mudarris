// The LAN exam server must outlive the screen: the manifest needs the
// foreground-service, wake-lock and network permissions and the service
// declaration with its Android 14 type (Task 31). Tests run with apps/teacher as
// the working directory.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final manifest = File(
    'android/app/src/main/AndroidManifest.xml',
  ).readAsStringSync();

  test('the exam service permissions are declared', () {
    for (final p in [
      'INTERNET',
      'ACCESS_NETWORK_STATE',
      'ACCESS_WIFI_STATE',
      'FOREGROUND_SERVICE',
      'FOREGROUND_SERVICE_DATA_SYNC',
      'WAKE_LOCK',
      'POST_NOTIFICATIONS',
    ]) {
      expect(
        manifest,
        contains('<uses-permission android:name="android.permission.$p"/>'),
        reason: p,
      );
    }
  });

  test(
    'the foreground service has the dataSync type and stops with the task',
    () {
      final service = RegExp(
        r'<service[^>]*ForegroundService[^>]*/>',
        dotAll: true,
      ).firstMatch(manifest);
      expect(service, isNotNull);
      final tag = service!.group(0)!;
      expect(
        tag,
        contains(
          'android:name="com.pravera.flutter_foreground_task.service.ForegroundService"',
        ),
      );
      expect(tag, contains('android:foregroundServiceType="dataSync"'));
      expect(tag, contains('android:exported="false"'));
      expect(tag, contains('android:stopWithTask="true"'));
    },
  );

  test('the hotspot-control permissions of the old app are not copied', () {
    expect(manifest, isNot(contains('TETHER_PRIVILEGED')));
    expect(manifest, isNot(contains('WRITE_SETTINGS')));
  });
}
