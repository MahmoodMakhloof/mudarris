import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/fake_profile.dart';
import '../../support/ffi_db_opener.dart';
import '../sync/harness.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';

/// 10:00 UTC on 1 Dec 2026 = 12:00 in Cairo, so today is 2026-12-01.
final _now = DateTime.utc(2026, 12, 1, 10);

Map<String, dynamic> invoiceJson(
  String studentId,
  String month, {
  String net = '300.00',
  String collected = '0.00',
  String status = 'pending',
  String? dueOn,
}) {
  final n = Money.parse(net);
  final c = Money.parse(collected);
  final remaining = status == 'cancelled'
      ? Money.zero
      : Money((n - c).piastres < 0 ? 0 : (n - c).piastres);
  return {
    'id': invoiceId(studentId, month),
    'studentId': studentId,
    'month': month,
    'groupId': null,
    'mode': 'monthly',
    'sessionCount': null,
    'pricing': null,
    'gross': net,
    'discount': '0.00',
    'adjustmentsTotal': '0.00',
    'net': net,
    'collected': collected,
    'overpaid': '0.00',
    'remaining': remaining.toWire(),
    'status': status,
    'lastReopenTs': null,
    'issuedOn': '$month-01',
    'dueOn': dueOn ?? '$month-28',
    'origin': 'job',
    'cancelledAt': null,
    'cancelReason': null,
    'updatedAt': '2026-12-01T00:00:00.000Z',
  };
}

void main() {
  late Database db;
  late Outbox outbox;

  MoneyRepository build({int graceDays = 0, DateTime? now}) => MoneyRepository(
    db: db,
    outbox: outbox,
    profile: FakeProfileAccess(profileJson(graceDays: graceDays)),
    now: () => now ?? _now,
  );

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
  });
  tearDown(() => db.close());

  Future<void> seedInvoice(Map<String, dynamic> j) async {
    final spec = feedTableFor('invoices')!;
    await db.insert(
      spec.table,
      spec.toRow(j['id'] as String, j),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>> lastPayload() async =>
      (await outbox.pending()).last.payloadMap;

  Future<void> expectRefused(MoneyRepository repo, String amount) async {
    final before = await outbox.count();
    await expectLater(
      repo.collect(studentId: _s1, month: '2026-12', amount: amount),
      throwsA(isA<CollectInputError>()),
      reason: 'amount "$amount"',
    );
    expect(await outbox.count(), before, reason: 'nothing enqueued: "$amount"');
  }

  group('payment.record', () {
    test('is registered with an Arabic label and collect_payments', () {
      final spec = kCommandSpecs['payment.record']!;
      expect(spec.labelAr, isNotEmpty);
      expect(spec.permission, 'collect_payments');
    });

    test(
      'Arabic-Indic digits and the Arabic decimal separator: 250.50',
      () async {
        await build().collect(
          studentId: _s1,
          month: '2026-12',
          amount: '٢٥٠٫٥٠',
        );
        expect(await lastPayload(), {
          'studentId': _s1,
          'month': '2026-12',
          'amount': '250.50',
          'method': 'cash',
        });
      },
    );

    test(
      'whole and one-decimal amounts get two decimals; grouping is read',
      () async {
        final repo = build();
        for (final (typed, wire) in [
          ('250', '250.00'),
          ('250.5', '250.50'),
          (' ١٬٢٥٠٫٥ ', '1250.50'),
          ('1,250.50', '1250.50'),
          ('1000000', '1000000.00'),
          ('0.01', '0.01'),
        ]) {
          await repo.collect(studentId: _s1, month: '2026-12', amount: typed);
          expect((await lastPayload())['amount'], wire, reason: typed);
        }
      },
    );

    test('the invalid-amount message says max two decimal places', () {
      expect(kAmountInvalidMessage, contains('رقمين بعد العلامة على الأكتر'));
      expect(kAmountInvalidMessage, isNot(contains('قرشين')));
    });

    test('0, over 1000000.00, junk and ambiguous input are refused', () async {
      final repo = build();
      for (final bad in [
        '',
        '0',
        '٠',
        '0.00',
        '1000000.01',
        '1000001',
        '-5',
        'abc',
        '12.345',
        // A decimal comma is never read as grouping: 250,50 would be 25050.
        '250,50',
        '١٢٣٬٤',
        '1.2.3',
        '٢٥٠ جنيه',
      ]) {
        await expectRefused(repo, bad);
      }
    });

    test('the month is YYYY-MM from 2020-01 to the tenant month + 2', () async {
      final repo = build();
      Future<void> ok(String m) async {
        await repo.collect(studentId: _s1, month: m, amount: '10');
        expect((await lastPayload())['month'], m);
      }

      await ok('2020-01');
      await ok('2026-12');
      await ok('2027-02');
      for (final bad in [
        '2019-12',
        '2027-03',
        '2026-13',
        '2026-00',
        '26-12',
        '2026-1',
        '',
      ]) {
        final before = await outbox.count();
        await expectLater(
          repo.collect(studentId: _s1, month: bad, amount: '10'),
          throwsA(isA<CollectInputError>()),
          reason: bad,
        );
        expect(await outbox.count(), before);
      }
    });

    test('the tenant month follows the tenant timezone, not UTC', () async {
      // 23:30 UTC on 31 Dec = 01:30 on 1 Jan in Cairo: tenant month is 2027-01.
      final repo = build(now: DateTime.utc(2026, 12, 31, 23, 30));
      await repo.collect(studentId: _s1, month: '2027-03', amount: '10');
      await expectLater(
        repo.collect(studentId: _s1, month: '2027-04', amount: '10'),
        throwsA(isA<CollectInputError>()),
      );
    });

    test(
      'method: default cash; instapay, wallet, other; restore/unknown refused',
      () async {
        final repo = build();
        for (final m in [
          PaymentMethod.instapay,
          PaymentMethod.wallet,
          PaymentMethod.other,
          PaymentMethod.cash,
        ]) {
          await repo.collect(
            studentId: _s1,
            month: '2026-12',
            amount: '10',
            method: m,
          );
          expect((await lastPayload())['method'], m.wire);
        }
        for (final bad in [PaymentMethod.restore, PaymentMethod.unknown]) {
          await expectLater(
            repo.collect(
              studentId: _s1,
              month: '2026-12',
              amount: '10',
              method: bad,
            ),
            throwsA(isA<CollectInputError>()),
          );
        }
      },
    );

    test('note is trimmed, omitted when empty, at most 500', () async {
      final repo = build();
      await repo.collect(
        studentId: _s1,
        month: '2026-12',
        amount: '10',
        note: '  دفعة أولى  ',
      );
      expect((await lastPayload())['note'], 'دفعة أولى');
      await repo.collect(
        studentId: _s1,
        month: '2026-12',
        amount: '10',
        note: '   ',
      );
      expect((await lastPayload()).containsKey('note'), isFalse);
      await repo.collect(
        studentId: _s1,
        month: '2026-12',
        amount: '10',
        note: 'ا' * 500,
      );
      expect((await lastPayload())['note'], hasLength(500));
      await expectLater(
        repo.collect(
          studentId: _s1,
          month: '2026-12',
          amount: '10',
          note: 'ا' * 501,
        ),
        throwsA(isA<CollectInputError>()),
      );
    });

    test('a bad student id is refused; the id is lowercased', () async {
      final repo = build();
      await expectLater(
        repo.collect(studentId: 'nope', month: '2026-12', amount: '10'),
        throwsA(isA<CollectInputError>()),
      );
      await repo.collect(
        studentId: _s1.toUpperCase(),
        month: '2026-12',
        amount: '10',
      );
      expect((await lastPayload())['studentId'], _s1);
    });

    test('the payload has exactly the strict-schema keys', () async {
      await build().collect(
        studentId: _s1,
        month: '2026-12',
        amount: '10',
        note: 'x',
      );
      expect((await lastPayload()).keys.toSet(), {
        'studentId',
        'month',
        'amount',
        'method',
        'note',
      });
    });

    test(
      'there is no client-side block: collect works whatever the tenant status',
      () async {
        // The server accepts a payment for a trial, past_due or suspended tenant; the
        // client has no gate at all. A pending tenant-status row changes nothing.
        for (final status in ['trial', 'past_due', 'suspended']) {
          await db.insert('sync_state', {
            'key': 'tenant_status',
            'value': status,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          await build().collect(studentId: _s1, month: '2026-12', amount: '10');
        }
        expect(await outbox.count(), 3);
      },
    );
  });

  group('applyLocal', () {
    test(
      'effective_ts is deterministic across re-projections; a missing outbox row throws',
      () async {
        await build().collect(studentId: _s1, month: '2026-12', amount: '10');
        final cmd = (await outbox.pending()).single;
        final spec = kCommandSpecs['payment.record']!;
        await db.delete('payment_events');
        await db.transaction(
          (tx) => spec.applyLocal(tx, cmd.payloadMap, cmd.commandId),
        );
        expect(
          (await db.query('payment_events')).single['effective_ts'],
          cmd.clientTs,
        );
        await expectLater(
          db.transaction(
            (tx) => spec.applyLocal(tx, cmd.payloadMap, 'no-such-command'),
          ),
          throwsStateError,
        );
      },
    );

    test(
      'inserts a pending payment_events row keyed by the commandId',
      () async {
        await build().collect(
          studentId: _s1,
          month: '2026-12',
          amount: '٢٥٠٫٥٠',
        );
        final cmd = (await outbox.pending()).single;
        final rows = await db.query('payment_events');
        final r = rows.single;
        expect(r['id'], cmd.commandId);
        expect(r['pending'], 1);
        expect(r['pending_command_id'], cmd.commandId);
        expect(r['kind'], 'payment');
        expect(r['invoice_id'], invoiceId(_s1, '2026-12'));
        expect(r['student_id'], _s1);
        expect(r['effective_ts'], cmd.clientTs);
        final data = jsonDecode(r['data']! as String) as Map<String, dynamic>;
        expect(data['amount'], '250.50');
        expect(data['clientTs'], cmd.clientTs);
        expect(data['effectiveTs'], cmd.clientTs);
        expect(data['method'], 'cash');
        // The row decodes as a feed row (so the same UI code reads either).
        final ev = PaymentEventRow.fromJson({'id': r['id'], ...data});
        expect(ev.amount, const Money(25050));
        expect(ev.kind, PaymentEventKind.payment);
      },
    );

    test(
      're-projection is idempotent and never overwrites an authoritative row',
      () async {
        await build().collect(studentId: _s1, month: '2026-12', amount: '100');
        final cmd = (await outbox.pending()).single;
        final spec = kCommandSpecs['payment.record']!;
        // Twice more: still one row.
        for (var i = 0; i < 2; i++) {
          await db.transaction(
            (tx) => spec.applyLocal(tx, cmd.payloadMap, cmd.commandId),
          );
        }
        expect(await db.query('payment_events'), hasLength(1));
        // The feed delivers the authoritative row (same id, server amount).
        final pe = feedTableFor('payment_events')!;
        await db.insert(
          pe.table,
          pe.toRow(cmd.commandId, {
            'id': cmd.commandId,
            'studentId': _s1,
            'invoiceId': invoiceId(_s1, '2026-12'),
            'month': '2026-12',
            'kind': 'payment',
            'amount': '100.00',
            'method': 'cash',
            'note': 'من الخادم',
            'clientTs': cmd.clientTs,
            'effectiveTs': cmd.clientTs,
            'receivedAt': cmd.clientTs,
            'actorId': 'u1',
          }),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        // A re-projection (the command is still queued) must leave it alone.
        await db.transaction(
          (tx) => spec.applyLocal(tx, cmd.payloadMap, cmd.commandId),
        );
        final r = (await db.query('payment_events')).single;
        expect(r['pending'], 0);
        expect(r['pending_command_id'], isNull);
        expect((jsonDecode(r['data']! as String) as Map)['note'], 'من الخادم');
      },
    );
  });

  group('the pending overlay', () {
    test(
      'displayCollected = server + pending; displayRemaining; both pending payments count',
      () async {
        await seedInvoice(
          invoiceJson(_s1, '2026-12', collected: '100.00', status: 'partial'),
        );
        final repo = build();
        var v = (await repo.invoices(month: '2026-12')).single;
        expect(v.pendingCollected, Money.zero);
        expect(v.displayCollected, const Money(10000));
        expect(v.displayRemaining, const Money(20000));

        await repo.collect(studentId: _s1, month: '2026-12', amount: '50');
        await repo.collect(studentId: _s1, month: '2026-12', amount: '25.25');
        v = (await repo.invoices(month: '2026-12')).single;
        expect(
          v.row.collected,
          const Money(10000),
          reason: 'server value is untouched',
        );
        expect(v.pendingCollected, const Money(7525));
        expect(v.displayCollected, const Money(17525));
        expect(v.displayRemaining, const Money(12475));
        expect(v.isPlaceholder, isFalse);
      },
    );

    test('displayRemaining never goes below zero (overpaid)', () async {
      await seedInvoice(invoiceJson(_s1, '2026-12', net: '100.00'));
      final repo = build();
      await repo.collect(studentId: _s1, month: '2026-12', amount: '150');
      final v = (await repo.invoices(month: '2026-12')).single;
      expect(v.displayCollected, const Money(15000));
      expect(v.displayRemaining, Money.zero);
    });

    test('only pending = 1 rows are summed (P3-8 c)', () async {
      await seedInvoice(invoiceJson(_s1, '2026-12', collected: '100.00'));
      final pe = feedTableFor('payment_events')!;
      // An authoritative event of the same invoice is not a pending one.
      await db.insert(
        pe.table,
        pe.toRow('e1', {
          'id': 'e1',
          'studentId': _s1,
          'invoiceId': invoiceId(_s1, '2026-12'),
          'month': '2026-12',
          'kind': 'payment',
          'amount': '100.00',
          'method': 'cash',
          'clientTs': '2026-12-01T09:00:00.000Z',
          'effectiveTs': '2026-12-01T09:00:00.000Z',
          'receivedAt': '2026-12-01T09:00:00.000Z',
          'actorId': 'u1',
        }),
      );
      final v = (await build().invoices(month: '2026-12')).single;
      expect(v.pendingCollected, Money.zero);
      expect(v.displayCollected, const Money(10000));
    });

    test('a pending payment is attributed to its own invoice only', () async {
      await seedInvoice(invoiceJson(_s1, '2026-12'));
      await seedInvoice(invoiceJson(_s2, '2026-12'));
      await seedInvoice(invoiceJson(_s1, '2026-11'));
      final repo = build();
      await repo.collect(studentId: _s1, month: '2026-12', amount: '40');
      final all = await repo.invoices();
      Money pendingOf(String s, String m) => all
          .firstWhere((v) => v.row.studentId == s && v.row.month == m)
          .pendingCollected;
      expect(pendingOf(_s1, '2026-12'), const Money(4000));
      expect(pendingOf(_s2, '2026-12'), Money.zero);
      expect(pendingOf(_s1, '2026-11'), Money.zero);
    });

    test(
      'a payment for a month with no invoice row shows a placeholder',
      () async {
        final repo = build();
        await repo.collect(studentId: _s1, month: '2027-01', amount: '80');
        final list = await repo.invoices();
        final v = list.single;
        expect(v.isPlaceholder, isTrue);
        expect(v.row.id, invoiceId(_s1, '2027-01'));
        expect(v.row.studentId, _s1);
        expect(v.row.month, '2027-01');
        expect(v.pendingCollected, const Money(8000));
        expect(v.displayCollected, const Money(8000));
        expect(v.overdue, isFalse);
        // The factory builds the same shape with nothing pending.
        final p = InvoiceView.placeholder(_s2, '2027-02');
        expect(p.row.id, invoiceId(_s2, '2027-02'));
        expect(p.pendingCollected, Money.zero);
        expect(p.isPlaceholder, isTrue);
      },
    );

    test(
      'filters: month, student, statuses (a placeholder is pending)',
      () async {
        await seedInvoice(invoiceJson(_s1, '2026-12'));
        await seedInvoice(
          invoiceJson(_s2, '2026-12', status: 'paid', collected: '300.00'),
        );
        await seedInvoice(invoiceJson(_s1, '2026-11', status: 'partial'));
        final repo = build();
        await repo.collect(studentId: _s2, month: '2027-01', amount: '5');
        Future<Set<String>> ids(List<InvoiceView> l) async => {
          for (final v in l) '${v.row.studentId.substring(34)}|${v.row.month}',
        };
        expect(await ids(await repo.invoices(month: '2026-12')), {
          'a1|2026-12',
          'a2|2026-12',
        });
        expect(await ids(await repo.invoices(studentId: _s1)), {
          'a1|2026-12',
          'a1|2026-11',
        });
        expect(
          await ids(
            await repo.invoices(
              statuses: {InvoiceStatus.pending, InvoiceStatus.partial},
            ),
          ),
          {'a1|2026-12', 'a1|2026-11', 'a2|2027-01'},
        );
        expect(await ids(await repo.invoices(statuses: {InvoiceStatus.paid})), {
          'a2|2026-12',
        });
        expect(await ids(await repo.invoices(month: '2027-01')), {
          'a2|2027-01',
        });
      },
    );

    test(
      'a pending payment on a filtered-out existing invoice is not a placeholder',
      () async {
        await seedInvoice(
          invoiceJson(_s1, '2026-12', status: 'paid', collected: '300.00'),
        );
        final repo = build();
        await repo.collect(studentId: _s1, month: '2026-12', amount: '5');
        final list = await repo.invoices(statuses: {InvoiceStatus.pending});
        expect(list, isEmpty);
      },
    );

    test('watchInvoices re-emits when a payment is collected', () async {
      await seedInvoice(invoiceJson(_s1, '2026-12'));
      final repo = build();
      final seen = <Money>[];
      final sub = repo
          .watchInvoices(month: '2026-12')
          .listen((l) => seen.add(l.single.displayCollected));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await repo.collect(studentId: _s1, month: '2026-12', amount: '30');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sub.cancel();
      expect(seen.first, Money.zero);
      expect(seen.last, const Money(3000));
    });
  });

  group('overdue (SYNC_PROTOCOL: Deriving state on the device)', () {
    Future<bool> overdue(
      String status, {
      required String dueOn,
      required DateTime now,
      int grace = 0,
    }) async {
      await db.delete('invoices');
      await seedInvoice(
        invoiceJson(_s1, '2026-11', status: status, dueOn: dueOn),
      );
      final repo = build(graceDays: grace, now: now);
      return (await repo.invoices()).single.overdue;
    }

    test(
      'pending/partial: true when today > dueOn + graceDays, not on the day',
      () async {
        final noon = DateTime.utc(2026, 12, 1, 10);
        for (final s in ['pending', 'partial']) {
          expect(
            await overdue(s, dueOn: '2026-11-30', now: noon),
            isTrue,
            reason: s,
          );
          expect(await overdue(s, dueOn: '2026-12-01', now: noon), isFalse);
          expect(await overdue(s, dueOn: '2026-12-02', now: noon), isFalse);
        }
      },
    );

    test('graceDays delay it by that many days', () async {
      final noon = DateTime.utc(2026, 12, 4, 10); // today = 2026-12-04
      expect(
        await overdue('pending', dueOn: '2026-11-30', now: noon, grace: 3),
        isTrue,
      );
      expect(
        await overdue('pending', dueOn: '2026-12-01', now: noon, grace: 3),
        isFalse,
        reason: '12-01 + 3 = 12-04, not before today',
      );
      expect(
        await overdue('pending', dueOn: '2026-12-01', now: noon, grace: 2),
        isTrue,
      );
    });

    test('paid and cancelled are never overdue', () async {
      final noon = DateTime.utc(2026, 12, 1, 10);
      expect(await overdue('paid', dueOn: '2026-01-31', now: noon), isFalse);
      expect(
        await overdue('cancelled', dueOn: '2026-01-31', now: noon),
        isFalse,
      );
    });

    test('today is the tenant day (Cairo), not the UTC day', () async {
      // 22:30 UTC on 30 Nov is already 1 Dec in Cairo (UTC+2): due 11-30 is overdue.
      expect(
        await overdue(
          'pending',
          dueOn: '2026-11-30',
          now: DateTime.utc(2026, 11, 30, 22, 30),
        ),
        isTrue,
      );
      // 21:30 UTC is still 30 Nov in Cairo: not overdue.
      expect(
        await overdue(
          'pending',
          dueOn: '2026-11-30',
          now: DateTime.utc(2026, 11, 30, 21, 30),
        ),
        isFalse,
      );
    });

    test(
      'false when the invoice is fully covered by pending payments',
      () async {
        await seedInvoice(invoiceJson(_s1, '2026-11', dueOn: '2026-11-10'));
        final repo = build();
        expect((await repo.invoices()).single.overdue, isTrue);
        await repo.collect(studentId: _s1, month: '2026-11', amount: '300');
        final v = (await repo.invoices()).single;
        expect(v.displayRemaining, Money.zero);
        expect(v.overdue, isFalse);
      },
    );

    test('today is read again on every call (it follows midnight)', () async {
      await seedInvoice(invoiceJson(_s1, '2026-11', dueOn: '2026-11-30'));
      var clock = DateTime.utc(2026, 11, 30, 10);
      final repo = MoneyRepository(
        db: db,
        outbox: outbox,
        profile: FakeProfileAccess(profileJson()),
        now: () => clock,
      );
      expect((await repo.invoices()).single.overdue, isFalse);
      clock = DateTime.utc(2026, 11, 30, 22, 30);
      expect((await repo.invoices()).single.overdue, isTrue);
    });
  });

  group('end to end through the fake server (flush, pull, ack fence)', () {
    late Harness h;
    late FeedApplier applier;
    late MoneyRepository repo;

    setUp(() async {
      h = await Harness.create(specs: kCommandSpecs);
      applier = FeedApplier(db: h.db, api: h.api, outbox: h.outbox);
      repo = MoneyRepository(
        db: h.db,
        outbox: h.outbox,
        profile: FakeProfileAccess(profileJson()),
        now: () => h.fake.now,
      );
    });
    tearDown(() => h.db.close());

    test(
      'offline collect: server + pending; after flush and pull pending = 0 and the server includes it',
      () async {
        final sid = newId();
        h.fake.seedEntity('students', {'id': sid, 'name': 'سلمى'});
        h.fake.seedEntity(
          'invoices',
          invoiceJson(sid, '2026-12', net: '300.00', dueOn: '2026-12-28'),
        );
        h.fake.seedPayment(sid, '2026-12', '100');
        await applier.pullAll();

        var v = (await repo.invoices(month: '2026-12')).single;
        expect(v.row.collected, const Money(10000));
        expect(v.displayCollected, const Money(10000));

        // The teacher records 150 offline.
        await repo.collect(studentId: sid, month: '2026-12', amount: '١٥٠');
        v = (await repo.invoices(month: '2026-12')).single;
        expect(v.pendingCollected, const Money(15000));
        expect(v.displayCollected, const Money(25000));
        expect(v.displayRemaining, const Money(5000));
        final cmd = (await h.outbox.pending()).single.commandId;

        // Flush: the server applies it. Pull: the feed carries invoice and event.
        expect((await h.engine.flush()).applied, 1);
        await applier.pullAll();

        final events = await h.db.query('payment_events');
        expect(events.where((e) => e['pending'] == 1), isEmpty);
        expect(
          events.where((e) => e['id'] == cmd),
          hasLength(1),
          reason: 'one row, not two',
        );
        v = (await repo.invoices(month: '2026-12')).single;
        expect(v.pendingCollected, Money.zero);
        expect(
          v.row.collected,
          const Money(25000),
          reason: 'the server includes it',
        );
        expect(
          v.displayCollected,
          const Money(25000),
          reason: 'never double counted',
        );
        expect(v.displayRemaining, const Money(5000));
        expect(await h.outbox.count(), 0);
      },
    );

    test('a placeholder becomes the real invoice after the pull', () async {
      final sid = newId();
      h.fake.seedEntity('students', {'id': sid, 'name': 'منى'});
      await applier.pullAll();
      await repo.collect(studentId: sid, month: '2026-12', amount: '70');
      var v = (await repo.invoices()).single;
      expect(v.isPlaceholder, isTrue);
      await h.engine.flush();
      await applier.pullAll();
      v = (await repo.invoices()).single;
      expect(v.isPlaceholder, isFalse);
      expect(v.row.collected, const Money(7000));
      expect(v.pendingCollected, Money.zero);
      expect(v.displayCollected, const Money(7000));
    });

    test(
      'a queued payment survives a full reset and stays counted once',
      () async {
        final sid = newId();
        h.fake.seedEntity('students', {'id': sid, 'name': 'سلمى'});
        h.fake.seedEntity('invoices', invoiceJson(sid, '2026-12'));
        await applier.pullAll();
        await repo.collect(studentId: sid, month: '2026-12', amount: '60');
        await applier.resetAndPull();
        await applier.resetAndPull();
        final v = (await repo.invoices(month: '2026-12')).single;
        expect(v.pendingCollected, const Money(6000));
        expect(await h.db.query('payment_events'), hasLength(1));
        expect(await h.outbox.count(), 1);
      },
    );
  });
}
