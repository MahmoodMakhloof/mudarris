import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/session/session_store.dart';
import 'package:mudarris_teacher/features/shell/recovery_notice.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/ffi_db_opener.dart';

void main() {
  late Database db;
  late DbRecoveryNoticeStore store;

  setUp(() async {
    sqfliteFfiInit();
    db = await FfiDbOpener().open('t1');
    store = DbRecoveryNoticeStore(() => db);
  });
  tearDown(() => db.close());

  Future<void> flag(Object? json) => db.insert(LocalTables.localPrefs, {
    'key': SessionPrefKeys.dbRecoveryNotice,
    'value': jsonEncode(json),
  });

  test('no flag, no notice', () async {
    expect(await store.read(), isNull);
  });

  test('reads the flag Task 12 wrote, with the lost count', () async {
    await flag({'at': 1000, 'lost': 4});
    final n = (await store.read())!;
    expect(n.lost, 4);
    expect(n.at, DateTime.fromMillisecondsSinceEpoch(1000));
  });

  test('an unknown count stays null', () async {
    await flag({'at': 1000, 'lost': null});
    expect((await store.read())!.lost, isNull);
  });

  test('dismiss deletes the flag: the notice is shown once', () async {
    await flag({'at': 1000, 'lost': null});
    await store.dismiss();
    expect(await store.read(), isNull);
    expect(await db.query(LocalTables.localPrefs), isEmpty);
  });

  test('a malformed flag still raises the notice (count unknown)', () async {
    await db.insert(LocalTables.localPrefs, {
      'key': SessionPrefKeys.dbRecoveryNotice,
      'value': 'not json',
    });
    final n = await store.read();
    expect(n, isNotNull);
    expect(n!.lost, isNull);
  });

  test('no open database, no notice', () async {
    expect(await DbRecoveryNoticeStore(() => null).read(), isNull);
  });
}
