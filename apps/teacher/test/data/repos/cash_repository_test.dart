import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/cash_repository.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/eventually.dart';
import '../../support/fake_profile.dart';
import '../../support/ffi_db_opener.dart';
import 'money_repository_test.dart' show invoiceJson;

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';

// Five in the afternoon in Cairo.
final _now = DateTime.utc(2026, 12, 4, 15);

String _uuid(int i) =>
    '00000000-0000-4000-8000-${i.toRadixString(16).padLeft(12, '0')}';

void main() {
  late Database db;
  late StreamController<void> pulls;
  late CashRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    pulls = StreamController<void>.broadcast();
    repo = CashRepository(
      db: db,
      profile: FakeProfileAccess(profileJson()),
      now: () => _now,
      changes: pulls.stream,
    );
  });
  tearDown(() async {
    await pulls.close();
    await db.close();
  });

  Future<void> put(String entity, String id, Map<String, dynamic> data) async {
    final spec = feedTableFor(entity)!;
    await db.insert(
      spec.table,
      spec.toRow(id, data),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> invoice(String studentId, String month, {String? undone}) => put(
    'invoices',
    invoiceId(studentId, month),
    {...invoiceJson(studentId, month), 'lastReopenTs': undone},
  );

  Future<void> event(
    int i,
    String at, {
    String studentId = _s1,
    String kind = 'payment',
    String? method = 'cash',
    String amount = '100.00',
    String? month = '2026-12',
    String? restores,
    String by = 'u1',
  }) => put('payment_events', _uuid(i), {
    'id': _uuid(i),
    'studentId': studentId,
    'invoiceId': month == null ? null : invoiceId(studentId, month),
    'month': month,
    'kind': kind,
    'amount': amount,
    'method': method,
    'note': null,
    'seenCollected': null,
    'seenEventIds': null,
    'restoresEventId': restores,
    'clientTs': at,
    'effectiveTs': at,
    'receivedAt': at,
    'actorId': by,
  });

  Future<List<CashEntry>> read(String from, [String? to]) =>
      repo.watch(from, to ?? from).first;

  /// What the sums are made of.
  Future<List<String>> counted(String from, [String? to]) async => [
    for (final e in await read(from, to))
      if (!e.undone) e.id,
  ];

  test('a payment is of the day it was taken on in Egypt, whatever month it '
      'pays', () async {
    await event(1, '2026-12-03T21:59:00.000Z');
    await event(2, '2026-12-03T22:30:00.000Z', month: '2026-11');
    await event(3, '2026-12-04T10:05:00.000Z', studentId: _s2);
    await event(4, '2026-12-04T22:00:00.000Z');
    expect(await repo.today(), '2026-12-04');
    expect(
      [for (final e in await read('2026-12-04')) (e.id, e.time, e.month)],
      [(_uuid(3), '12:05', '2026-12'), (_uuid(2), '00:30', '2026-11')],
    );
    expect((await read('2026-12-03')).single.id, _uuid(1));
    expect(await read('2026-12-01', '2026-12-31'), hasLength(4));
    expect(await read('2026-11-01', '2026-11-31'), isEmpty);
  });

  test('credit is not cash, and what was given back goes out', () async {
    await event(1, '2026-12-04T10:00:00.000Z', method: 'instapay');
    await event(2, '2026-12-04T11:00:00.000Z', kind: 'credit', method: null);
    await event(
      3,
      '2026-12-04T12:00:00.000Z',
      kind: 'refund',
      method: null,
      month: null,
      amount: '40.00',
    );
    final [back, paid] = await read('2026-12-04');
    expect(
      (back.back, back.amount.toWire(), back.method),
      (true, '40.00', null),
    );
    expect(
      (paid.back, paid.method, paid.actorId),
      (false, PaymentMethod.instapay, 'u1'),
    );
  });

  test('an undone payment is out of its day, and back in it when it is '
      'restored', () async {
    await invoice(_s1, '2026-12', undone: '2026-12-02T12:00:00.000Z');
    await event(1, '2026-12-01T10:00:00.000Z');
    await event(2, '2026-12-01T11:00:00.000Z');
    await event(3, '2026-12-03T10:00:00.000Z', amount: '70.00');
    await event(
      9,
      '2026-12-02T12:00:00.000Z',
      kind: 'reopen',
      method: null,
      amount: '0.00',
      by: 'u2',
    );
    // Out of every sum, and still there to be seen with who undid it.
    expect(
      [
        for (final e in await read('2026-12-01'))
          (e.undone, e.actorId, e.undoneBy),
      ],
      [(true, 'u1', 'u2'), (true, 'u1', 'u2')],
    );
    expect((await read('2026-12-03')).single.amount.toWire(), '70.00');

    await event(
      4,
      '2026-12-04T10:00:00.000Z',
      method: 'restore',
      restores: _uuid(1),
    );
    expect(await counted('2026-12-01'), [_uuid(1)]);
    // No money moved on the day it was put back.
    expect(await read('2026-12-04'), isEmpty);

    // Undone with the rest and put back again: it still counts once, on its own day.
    await invoice(_s1, '2026-12', undone: '2026-12-05T10:00:00.000Z');
    expect(await counted('2026-12-01', '2026-12-31'), isEmpty);
    await event(
      5,
      '2026-12-06T10:00:00.000Z',
      method: 'restore',
      restores: _uuid(4),
    );
    expect(await counted('2026-12-01', '2026-12-31'), [_uuid(1)]);
  });

  test('a payment taken without the net is in the drawer at once', () async {
    await invoice(_s1, '2026-12');
    final money = MoneyRepository(
      db: db,
      outbox: Outbox(db, now: () => _now),
      profile: FakeProfileAccess(profileJson()),
      now: () => _now,
    );
    final seen = <List<CashEntry>>[];
    final sub = repo.watch('2026-12-04', '2026-12-04').listen(seen.add);
    await eventually(() => seen.isNotEmpty);
    await money.collect(
      studentId: _s1,
      month: '2026-12',
      amount: '150',
      method: PaymentMethod.wallet,
    );
    pulls.add(null);
    await eventually(() => seen.length > 1);
    await sub.cancel();
    expect(seen.first, isEmpty);
    final e = seen.last.single;
    expect(
      (e.amount.toWire(), e.method, e.pending, e.actorId, e.date),
      ('150.00', PaymentMethod.wallet, true, null, '2026-12-04'),
    );
  });

  test(
    'the names of who takes money stay for a phone without the net',
    () async {
      expect(await repo.names(), isEmpty);
      await repo.keepNames({'u1': 'محمود', 'u2': 'سارة'});
      await repo.keepNames({'u1': 'محمود السيد'});
      expect(await repo.names(), {'u1': 'محمود السيد'});
    },
  );
}
