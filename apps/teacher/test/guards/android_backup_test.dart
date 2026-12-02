// Ruling P3-BACKUP: no OS backup or device transfer of the encrypted DBs or the
// secure prefs (a DB restored without its Keystore-wrapped key is unreadable).
// Tests run with apps/teacher as the working directory.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const res = 'android/app/src/main/res/xml';
  final manifest = File(
    'android/app/src/main/AndroidManifest.xml',
  ).readAsStringSync();

  test('backup is off and both rule files are referenced', () {
    expect(manifest, contains('android:allowBackup="false"'));
    expect(manifest, contains('android:fullBackupContent="@xml/backup_rules"'));
    expect(
      manifest,
      contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
    );
  });

  test('the rules exclude databases and shared prefs everywhere', () {
    final legacy = File('$res/backup_rules.xml').readAsStringSync();
    final modern = File('$res/data_extraction_rules.xml').readAsStringSync();
    for (final domain in ['database', 'sharedpref', 'root', 'file']) {
      final rule = '<exclude domain="$domain" path="." />';
      expect(legacy, contains(rule));
      // Once under <cloud-backup>, once under <device-transfer>.
      expect(rule.allMatches(modern).length, 2, reason: domain);
    }
    expect(modern, contains('<cloud-backup>'));
    expect(modern, contains('<device-transfer>'));
  });
}
