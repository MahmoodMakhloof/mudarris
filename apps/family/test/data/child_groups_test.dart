import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/db.dart';
import 'package:mudarris_family/data/keyring_store.dart';

import '../support/ffi_db_opener.dart';

RedeemResult redeem(
  String tenant,
  String student,
  String name, {
  String scope = 'parent',
}) => RedeemResult.fromJson({
  'scope': scope,
  'student': {'id': student, 'name': name},
  'tenant': {'id': tenant, 'displayName': 'م'},
  'deviceToken': 'tok-$tenant-$student-$scope',
});

void main() {
  late Database db;
  late KeyringStore store;
  late ChildGroups groups;

  setUp(() async {
    db = await FfiDbOpener().open();
    store = KeyringStore(db, FakeSecureKv());
    groups = ChildGroups(db);
  });
  tearDown(() => db.close());

  Future<(KeyEntry, String)> add(String t, String s, String n) async {
    final e = await store.add(redeem(t, s, n), 'c');
    return (e, await groups.assign(e));
  }

  test('same normalised name across teachers joins one group', () async {
    final (_, g1) = await add('t1', 's1', 'عُمَر أحمد');
    final (_, g2) = await add('t2', 's9', 'عمر  احمد');
    expect(g2, g1);
    final all = await groups.groups();
    expect(all, hasLength(1));
    expect(all.single.entries, hasLength(2));
    expect(all.single.displayName, 'عُمَر أحمد');
  });

  test('word-prefix with at least 2 words joins; 1 word does not', () async {
    final (_, g1) = await add('t1', 's1', 'عمر احمد');
    final (_, g2) = await add('t2', 's2', 'عمر احمد علي');
    expect(g2, g1);
    final (_, g3) = await add('t3', 's3', 'عمر');
    expect(g3, isNot(g1));
    final (_, g4) = await add('t4', 's4', 'احمد علي');
    expect(g4, isNot(g1)); // not a prefix
  });

  test('different names make different groups', () async {
    final (_, g1) = await add('t1', 's1', 'عمر احمد');
    final (_, g2) = await add('t1', 's2', 'سلمى احمد');
    expect(g2, isNot(g1));
    expect((await groups.groups()).map((g) => g.displayName), [
      'عمر احمد',
      'سلمى احمد',
    ]);
  });

  test('assign is stable for an entry already in a group (re-scan)', () async {
    final (e, g1) = await add('t1', 's1', 'عمر احمد');
    final again = await store.add(redeem('t1', 's1', 'عمر احمد علي'), 'c');
    expect(again.groupId, g1);
    expect(await groups.assign(again), g1);
    expect(await groups.groups(), hasLength(1));
    expect(e.entryId, again.entryId);
  });

  test('rename changes the display name', () async {
    final (_, g) = await add('t1', 's1', 'عمر احمد');
    await groups.rename(g, 'عمورة');
    expect((await groups.groups()).single.displayName, 'عمورة');
  });

  test(
    'split moves the entry to a new manual group that auto-match skips',
    () async {
      final (_, g) = await add('t1', 's1', 'عمر احمد');
      final (e2, _) = await add('t2', 's2', 'عمر احمد');
      await groups.split(e2.entryId);
      final all = await groups.groups();
      expect(all, hasLength(2));
      final manual = all.firstWhere((x) => x.manual);
      expect(manual.entries.single.entryId, e2.entryId);
      expect(manual.groupId, isNot(g));
      // A third same-named entry joins the auto group, not the manual one.
      final (_, g3) = await add('t3', 's3', 'عمر احمد');
      expect(g3, g);
    },
  );

  test('split of the only entry leaves no empty group behind', () async {
    final (e, g) = await add('t1', 's1', 'عمر احمد');
    await groups.split(e.entryId);
    final all = await groups.groups();
    expect(all, hasLength(1));
    expect(all.single.groupId, isNot(g));
  });

  test('assign throws for an unknown entry and leaves no group', () async {
    final e = await store.add(redeem('t1', 's1', 'عمر أحمد'), 'c');
    await store.remove(e.entryId);
    await expectLater(groups.assign(e), throwsStateError);
    expect(await db.query('child_groups'), isEmpty);
  });

  test('merge throws when group a does not exist', () async {
    final e = await store.add(redeem('t1', 's1', 'عمر أحمد'), 'c');
    final b = await groups.assign(e);
    await expectLater(groups.merge('missing', b), throwsStateError);
    expect((await groups.groups()).single.groupId, b);
  });

  test('merge moves entries into a and deletes b', () async {
    final (_, a) = await add('t1', 's1', 'عمر احمد');
    final (_, b) = await add('t1', 's2', 'سلمى');
    await groups.merge(a, b);
    final all = await groups.groups();
    expect(all, hasLength(1));
    expect(all.single.groupId, a);
    expect(all.single.entries, hasLength(2));
    await groups.merge(a, a); // no-op
    expect(await groups.groups(), hasLength(1));
  });

  test('removing the last entry of a group deletes the group', () async {
    final (e1, _) = await add('t1', 's1', 'عمر احمد');
    final (e2, _) = await add('t2', 's2', 'عمر احمد');
    await store.remove(e1.entryId);
    expect(await groups.groups(), hasLength(1));
    await store.remove(e2.entryId);
    expect(await groups.groups(), isEmpty);
    expect(await db.query('child_groups'), isEmpty);
  });

  test('groups persist across a reopen of the DB', () async {
    final o = FfiDbOpener(directory: _tmp.path);
    final r = await openFamilyDb(o);
    final s = KeyringStore(r.db, FakeSecureKv());
    final g = ChildGroups(r.db);
    final e = await s.add(redeem('t1', 's1', 'عمر احمد'), 'c');
    final id = await g.assign(e);
    await r.db.close();
    final r2 = await openFamilyDb(o);
    final all = await ChildGroups(r2.db).groups();
    expect(all.single.groupId, id);
    expect(all.single.entries.single.entryId, e.entryId);
    await r2.db.close();
  });
}

final _tmp = Directory.systemTemp.createTempSync('fam_grp_');
