import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/recovery_notice.dart';

import '../support/ffi_db_opener.dart';

void main() {
  late Database db;
  setUp(() async => db = await FfiDbOpener().open());
  tearDown(() => db.close());

  test('recovered result shows the notice once and clears the flag', () async {
    await db.insert('prefs', {'key': recoveryPrefKey, 'value': '1'});
    final n = RecoveryNotice(
      FamilyDbResult(db: db, recoveredFromUnreadable: true),
    );
    await n.init();
    expect(n.visible.value, isTrue);
    expect(await readRecoveryFlag(db), isFalse);
    n.dismiss();
    expect(n.visible.value, isFalse);
    // A second init in the same process never re-shows it.
    await n.init();
    expect(n.visible.value, isFalse);
  });

  test('prefs flag alone (from a previous launch) shows it', () async {
    await db.insert('prefs', {'key': recoveryPrefKey, 'value': '1'});
    final n = RecoveryNotice(
      FamilyDbResult(db: db, recoveredFromUnreadable: false),
    );
    await n.init();
    expect(n.visible.value, isTrue);
    expect(await readRecoveryFlag(db), isFalse);
  });

  test('no recovery, no notice', () async {
    final n = RecoveryNotice(
      FamilyDbResult(db: db, recoveredFromUnreadable: false),
    );
    await n.init();
    expect(n.visible.value, isFalse);
  });
}
