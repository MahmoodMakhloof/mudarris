import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_api/testing.dart';
import 'package:mudarris_teacher/data/db/tables.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/sync/command_specs.dart';
import 'package:mudarris_teacher/data/sync/feed_applier.dart';
import 'package:mudarris_teacher/data/sync/outbox.dart';
import 'package:mudarris_teacher/features/sync/sync_status_page.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../support/fake_profile.dart';
import '../../support/ffi_db_opener.dart';
import '../sync/harness.dart';
import 'money_repository_test.dart' show invoiceJson;

const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
final _now = DateTime.utc(2026, 12, 1, 10);

String _uuid(int i) =>
    '00000000-0000-4000-8000-${i.toRadixString(16).padLeft(12, '0')}';

void main() {
  late Database db;
  late Outbox outbox;
  late MoneyRepository repo;

  setUp(() async {
    db = await FfiDbOpener().open('t1');
    outbox = Outbox(db);
    repo = MoneyRepository(
      db: db,
      outbox: outbox,
      profile: FakeProfileAccess(profileJson()),
      now: () => _now,
    );
  });
  tearDown(() => db.close());

  Future<void> put(String entity, String id, Map<String, dynamic> data) async {
    final spec = feedTableFor(entity)!;
    await db.insert(
      spec.table,
      spec.toRow(id, data),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> invoice(
    String studentId,
    String month, {
    String net = '300.00',
    String collected = '0.00',
    String status = 'pending',
    String? lastReopenTs,
  }) => put('invoices', invoiceId(studentId, month), {
    ...invoiceJson(
      studentId,
      month,
      net: net,
      collected: collected,
      status: status,
    ),
    'lastReopenTs': lastReopenTs,
  });

  Future<void> event(
    String id,
    String studentId,
    String month, {
    String kind = 'payment',
    String? amount = '100.00',
    String effectiveTs = '2026-12-01T08:00:00.000Z',
    String? invoice,
  }) => put('payment_events', id, {
    'id': id,
    'studentId': studentId,
    'invoiceId': invoice ?? invoiceId(studentId, month),
    'month': month,
    'kind': kind,
    'amount': amount,
    'method': kind == 'payment' ? 'cash' : null,
    'note': null,
    'seenCollected': null,
    'seenEventIds': null,
    'restoresEventId': null,
    'clientTs': effectiveTs,
    'effectiveTs': effectiveTs,
    'receivedAt': effectiveTs,
    'actorId': 'u1',
  });

  Future<Map<String, dynamic>> last() async =>
      (await outbox.pending()).last.payloadMap;
  Future<String> lastType() async => (await outbox.pending()).last.type;

  Future<void> expectNothingEnqueued(Future<void> Function() call) async {
    final before = await outbox.count();
    await expectLater(call(), throwsA(anything));
    expect(await outbox.count(), before);
  }

  group('payment.reopen', () {
    test('every money command is registered with a label and permission', () {
      const perms = {
        'payment.reopen': 'edit_invoices',
        'money_conflict.resolve': 'edit_invoices',
        'invoice_adjustment.confirm': 'edit_invoices',
        'invoice_adjustment.dismiss': 'edit_invoices',
        'credit.apply': 'edit_invoices',
        'credit.refund': 'edit_invoices',
        'invoice.create': 'edit_invoices',
        'invoice.cancel': 'edit_invoices',
        'invoice.uncancel': 'edit_invoices',
        'invoice.adjust': 'edit_invoices',
        'billing_calendar.set': 'manage_settings',
      };
      for (final e in perms.entries) {
        final spec = kCommandSpecs[e.key];
        expect(spec, isNotNull, reason: e.key);
        expect(spec!.permission, e.value, reason: e.key);
        expect(spec.labelAr, isNotEmpty, reason: e.key);
      }
    });

    test(
      'a reopen right after an offline collect lists that collect commandId',
      () async {
        await invoice(_s1, '2026-12', collected: '100.00', status: 'partial');
        await event(_uuid(1), _s1, '2026-12');
        await repo.collect(studentId: _s1, month: '2026-12', amount: '50');
        final collectId = (await outbox.pending()).single.commandId;

        await repo.reopen(invoiceId(_s1, '2026-12'), reason: 'خطأ في الإدخال');

        final p = await last();
        expect(await lastType(), 'payment.reopen');
        expect(p['studentId'], _s1);
        expect(p['month'], '2026-12');
        expect(p['seenEventIds'], containsAll([_uuid(1), collectId]));
        expect((p['seenEventIds'] as List).length, 2);
        // seenCollected is what the device displayed: 100 server + 50 pending.
        expect(p['seenCollected'], '150.00');
        expect(p['reason'], 'خطأ في الإدخال');
        expect(p.keys.toSet(), {
          'studentId',
          'month',
          'seenCollected',
          'seenEventIds',
          'reason',
        });
      },
    );

    test('reason is trimmed and omitted when empty', () async {
      await invoice(_s1, '2026-12');
      await repo.reopen(invoiceId(_s1, '2026-12'), reason: '   ');
      expect((await last()).containsKey('reason'), isFalse);
      await expectNothingEnqueued(
        () => repo.reopen(invoiceId(_s1, '2026-12'), reason: 'ا' * 501),
      );
    });

    test(
      'only counted events are seen: a reopen voids the earlier ones',
      () async {
        await invoice(
          _s1,
          '2026-12',
          collected: '40.00',
          status: 'partial',
          lastReopenTs: '2026-12-01T09:00:00.000Z',
        );
        await event(
          _uuid(1),
          _s1,
          '2026-12',
          effectiveTs: '2026-12-01T08:00:00.000Z',
        );
        await event(
          _uuid(2),
          _s1,
          '2026-12',
          amount: '40.00',
          effectiveTs: '2026-12-01T09:30:00.000Z',
        );
        // never summed: reopen and refund rows, and another invoice's events
        await event(_uuid(3), _s1, '2026-12', kind: 'reopen', amount: null);
        await event(_uuid(4), _s1, '2026-12', kind: 'refund', amount: '5.00');
        await event(_uuid(5), _s1, '2026-11');
        await event(_uuid(6), _s2, '2026-12');
        final seen = await repo.reopenSeen(invoiceId(_s1, '2026-12'));
        expect(seen.eventIds, [_uuid(2)]);
        expect(seen.collected, const Money(4000));
      },
    );

    test('a counted credit event is seen too', () async {
      await invoice(_s1, '2026-12', collected: '150.00', status: 'partial');
      await event(_uuid(1), _s1, '2026-12');
      await event(_uuid(2), _s1, '2026-12', kind: 'credit', amount: '50.00');
      final seen = await repo.reopenSeen(invoiceId(_s1, '2026-12'));
      expect(seen.eventIds.toSet(), {_uuid(1), _uuid(2)});
    });

    test('no events and nothing collected is a valid empty list', () async {
      await invoice(_s1, '2026-12');
      final seen = await repo.reopenSeen(invoiceId(_s1, '2026-12'));
      expect(seen.eventIds, isEmpty);
      expect(seen.collected, Money.zero);
    });

    test(
      'cash the device cannot list (no payment_events synced) refuses the reopen',
      () async {
        // The invoice says 100 was collected but no event is on the phone, which
        // is what a user without view_payments has. An empty list would flag
        // everything the reopen voids.
        await invoice(_s1, '2026-12', collected: '100.00', status: 'partial');
        await expectLater(
          repo.reopenSeen(invoiceId(_s1, '2026-12')),
          throwsA(isA<ReopenUnavailable>()),
        );
        await expectNothingEnqueued(
          () => repo.reopen(invoiceId(_s1, '2026-12')),
        );
      },
    );

    test('events that do not add up to collected refuse the reopen', () async {
      await invoice(_s1, '2026-12', collected: '100.00', status: 'partial');
      await event(_uuid(1), _s1, '2026-12', amount: '60.00');
      await expectNothingEnqueued(() => repo.reopen(invoiceId(_s1, '2026-12')));
    });

    test('more than 200 seen events cannot be sent: refused', () async {
      await invoice(_s1, '2026-12', collected: '201.00', status: 'partial');
      for (var i = 0; i < 201; i++) {
        await event(_uuid(1000 + i), _s1, '2026-12', amount: '1.00');
      }
      await expectLater(
        repo.reopenSeen(invoiceId(_s1, '2026-12')),
        throwsA(isA<ReopenUnavailable>()),
      );
    });

    test('an unknown invoice id is refused', () async {
      await expectNothingEnqueued(() => repo.reopen(invoiceId(_s1, '2026-12')));
    });

    test(
      'a month with only a pending payment (no invoice yet) lists it',
      () async {
        await repo.collect(studentId: _s1, month: '2026-12', amount: '30');
        final id = (await outbox.pending()).single.commandId;
        await repo.reopen(invoiceId(_s1, '2026-12'));
        final p = await last();
        expect(p['seenEventIds'], [id]);
        expect(p['seenCollected'], '30.00');
      },
    );

    test(
      'a payment still in the outbox without a projected row is listed',
      () async {
        // The projection row can be gone (cleared) while the command is queued.
        await invoice(_s1, '2026-12');
        await repo.collect(studentId: _s1, month: '2026-12', amount: '30');
        final id = (await outbox.pending()).single.commandId;
        await db.delete('payment_events', where: 'id = ?', whereArgs: [id]);
        final seen = await repo.reopenSeen(invoiceId(_s1, '2026-12'));
        expect(seen.eventIds, [id]);
      },
    );

    test('the pending payment of another month is not listed', () async {
      await invoice(_s1, '2026-12');
      await invoice(_s1, '2026-11');
      await repo.collect(studentId: _s1, month: '2026-11', amount: '30');
      final seen = await repo.reopenSeen(invoiceId(_s1, '2026-12'));
      expect(seen.eventIds, isEmpty);
    });
  });

  group('money_conflict.resolve', () {
    Future<String> conflict(
      String kind, {
      String status = 'open',
      String amount = '50.00',
    }) async {
      final id = _uuid(500 + kind.length);
      await put('money_conflicts', id, {
        'id': id,
        'studentId': _s1,
        'invoiceId': invoiceId(_s1, '2026-12'),
        'kind': kind,
        'amount': amount,
        'paymentEventId': null,
        'status': status,
        'resolution': null,
        'resolvedBy': null,
        'resolvedAt': null,
        'acknowledgedAmount': null,
        'eventIds': kind == 'voided_payment' ? [_uuid(1)] : null,
        'acknowledgedEventIds': null,
        'createdAt': '2026-12-01T09:00:00.000Z',
      });
      return id;
    }

    test(
      'acknowledge and restore_payment payloads; row resolves locally',
      () async {
        final over = await conflict('overpayment');
        final voided = await conflict('voided_payment');
        await repo.resolveConflict(over, ConflictAction.acknowledge);
        expect(await last(), {'id': over, 'action': 'acknowledge'});
        await repo.resolveConflict(voided, ConflictAction.restorePayment);
        expect(await last(), {'id': voided, 'action': 'restore_payment'});
        final rows = await repo.watchConflicts().first;
        expect(
          rows,
          isEmpty,
          reason: 'both resolved locally, hidden as not open',
        );
      },
    );

    test('restore_payment on a non-voided conflict is refused', () async {
      final over = await conflict('overpayment');
      await expectNothingEnqueued(
        () => repo.resolveConflict(over, ConflictAction.restorePayment),
      );
    });

    test('a resolved conflict is refused; a bad id is refused', () async {
      final done = await conflict('credit_overdrawn', status: 'resolved');
      await expectNothingEnqueued(
        () => repo.resolveConflict(done, ConflictAction.acknowledge),
      );
      await expectNothingEnqueued(
        () => repo.resolveConflict('nope', ConflictAction.acknowledge),
      );
    });

    test('re-projection is idempotent', () async {
      final over = await conflict('overpayment');
      await repo.resolveConflict(over, ConflictAction.acknowledge);
      final cmd = (await outbox.pending()).single;
      await db.transaction(
        (tx) => kCommandSpecs['money_conflict.resolve']!.applyLocal(
          tx,
          cmd.payloadMap,
          cmd.commandId,
        ),
      );
      final row = (await db.query('money_conflicts')).single;
      expect(row['status'], 'resolved');
    });
  });

  group('invoice_adjustment.confirm / dismiss', () {
    Future<String> adjustment({String status = 'proposed'}) async {
      final id = _uuid(700);
      await put('invoice_adjustments', id, {
        'id': id,
        'invoiceId': invoiceId(_s1, '2026-12'),
        'studentId': _s1,
        'month': '2026-12',
        'kind': 'rules',
        'delta': '20.00',
        'proposedGross': '320.00',
        'proposedDiscount': '0.00',
        'reason': 'rules_changed',
        'note': null,
        'status': status,
        'createdBy': null,
        'decidedBy': null,
        'decidedAt': null,
        'createdAt': '2026-12-01T09:00:00.000Z',
      });
      return id;
    }

    test('payload is exactly {id} and the proposal leaves the list', () async {
      final id = await adjustment();
      expect((await repo.watchAdjustments().first).single.id, id);
      await repo.confirmAdjustment(id);
      expect(await last(), {'id': id});
      expect(await lastType(), 'invoice_adjustment.confirm');
      expect(await repo.watchAdjustments().first, isEmpty);
    });

    test('dismiss uses its own type', () async {
      final id = await adjustment();
      await repo.dismissAdjustment(id);
      expect(await lastType(), 'invoice_adjustment.dismiss');
      expect(await last(), {'id': id});
    });

    test('a decided or unknown proposal is refused', () async {
      final id = await adjustment(status: 'confirmed');
      await expectNothingEnqueued(() => repo.confirmAdjustment(id));
      await expectNothingEnqueued(() => repo.dismissAdjustment('x'));
    });
  });

  group('credit.apply / credit.refund', () {
    test('apply payload: amount normalised, month range checked', () async {
      await repo.applyCredit(studentId: _s1, month: '2026-12', amount: '٥٠٫٥');
      expect(await last(), {
        'studentId': _s1,
        'month': '2026-12',
        'amount': '50.50',
      });
      for (final bad in ['0', '1000000.01', 'abc', '250,50', '']) {
        await expectNothingEnqueued(
          () => repo.applyCredit(studentId: _s1, month: '2026-12', amount: bad),
        );
      }
      await expectNothingEnqueued(
        () => repo.applyCredit(studentId: _s1, month: '2019-12', amount: '5'),
      );
      await expectNothingEnqueued(
        () => repo.applyCredit(studentId: 'x', month: '2026-12', amount: '5'),
      );
    });

    test('refund payload: note trimmed, optional, <= 500', () async {
      await repo.refundCredit(studentId: _s1, amount: '20', note: ' كاش ');
      expect(await last(), {
        'studentId': _s1,
        'amount': '20.00',
        'note': 'كاش',
      });
      await repo.refundCredit(studentId: _s2, amount: '20', note: '');
      expect((await last()).containsKey('note'), isFalse);
      await expectNothingEnqueued(
        () => repo.refundCredit(studentId: _s1, amount: '20', note: 'ا' * 501),
      );
      await expectNothingEnqueued(
        () => repo.refundCredit(studentId: _s1, amount: '0'),
      );
    });

    test(
      'a second credit.refund for a student with one queued is refused',
      () async {
        await repo.refundCredit(studentId: _s1, amount: '20');
        await expectNothingEnqueued(
          () => repo.refundCredit(studentId: _s1, amount: '20'),
        );
        await expectNothingEnqueued(
          () => repo.refundCredit(studentId: _s1, amount: '5'),
        );
        expect(await repo.hasPendingCredit(_s1, 'credit.refund'), isTrue);
        // another student, and the other command type, are unaffected
        await repo.refundCredit(studentId: _s2, amount: '20');
        await repo.applyCredit(studentId: _s1, month: '2026-12', amount: '5');
        // once the queued one is gone (acked), a new refund is allowed again
        await db.delete(LocalTables.outbox);
        expect(await repo.hasPendingCredit(_s1, 'credit.refund'), isFalse);
        await repo.refundCredit(studentId: _s1, amount: '20');
      },
    );

    test(
      'a second credit.apply for a student with one queued is refused',
      () async {
        await repo.applyCredit(studentId: _s1, month: '2026-12', amount: '5');
        await expectNothingEnqueued(
          () => repo.applyCredit(studentId: _s1, month: '2026-12', amount: '5'),
        );
        await expectNothingEnqueued(
          () => repo.applyCredit(studentId: _s1, month: '2026-11', amount: '5'),
        );
      },
    );

    test('watchCredits reads the student_credits feed rows', () async {
      await put('student_credits', _s1, {'studentId': _s1, 'balance': '75.00'});
      expect(await repo.watchCredits().first, {_s1: const Money(7500)});
    });
  });

  group('invoice.create / cancel / uncancel / adjust', () {
    test('create, cancel (with reason), uncancel payloads', () async {
      await repo.createInvoice(studentId: _s1, month: '2026-12');
      expect(await last(), {'studentId': _s1, 'month': '2026-12'});
      await repo.cancelInvoice(
        studentId: _s1,
        month: '2026-12',
        reason: ' ترك المجموعة ',
      );
      expect(await last(), {
        'studentId': _s1,
        'month': '2026-12',
        'reason': 'ترك المجموعة',
      });
      await repo.cancelInvoice(studentId: _s1, month: '2026-12');
      expect(await last(), {'studentId': _s1, 'month': '2026-12'});
      await repo.uncancelInvoice(studentId: _s1, month: '2026-12');
      expect(await lastType(), 'invoice.uncancel');
      expect(await last(), {'studentId': _s1, 'month': '2026-12'});
    });

    test(
      'cancel reason over 200 and a bad month/student are refused',
      () async {
        await expectNothingEnqueued(
          () => repo.cancelInvoice(
            studentId: _s1,
            month: '2026-12',
            reason: 'ا' * 201,
          ),
        );
        await expectNothingEnqueued(
          () => repo.createInvoice(studentId: _s1, month: '2026-13'),
        );
        await expectNothingEnqueued(
          () => repo.createInvoice(studentId: 'bad', month: '2026-12'),
        );
        await expectNothingEnqueued(
          () => repo.uncancelInvoice(studentId: _s1, month: '2030-01'),
        );
      },
    );

    test(
      'adjust: signed delta, Arabic minus and digits, reason required',
      () async {
        await repo.adjustInvoice(
          studentId: _s1,
          month: '2026-12',
          delta: '-٢٥٫٥',
          reason: ' خصم استثنائي ',
        );
        expect(await last(), {
          'studentId': _s1,
          'month': '2026-12',
          'delta': '-25.50',
          'reason': 'خصم استثنائي',
        });
        await repo.adjustInvoice(
          studentId: _s1,
          month: '2026-12',
          delta: '+10',
          reason: 'مصاريف كتاب',
        );
        expect((await last())['delta'], '10.00');
        for (final bad in [
          '0',
          '-0.00',
          '1000000.01',
          '-1000000.01',
          'x',
          '5,5',
        ]) {
          await expectNothingEnqueued(
            () => repo.adjustInvoice(
              studentId: _s1,
              month: '2026-12',
              delta: bad,
              reason: 'سبب',
            ),
          );
        }
        await expectNothingEnqueued(
          () => repo.adjustInvoice(
            studentId: _s1,
            month: '2026-12',
            delta: '5',
            reason: '  ',
          ),
        );
        await expectNothingEnqueued(
          () => repo.adjustInvoice(
            studentId: _s1,
            month: '2026-12',
            delta: '5',
            reason: 'ا' * 201,
          ),
        );
        await repo.adjustInvoice(
          studentId: _s1,
          month: '2026-12',
          delta: '-1000000',
          reason: 'حد',
        );
        expect((await last())['delta'], '-1000000.00');
      },
    );
  });

  group('billing_calendar.set', () {
    test('payload is {month, percent} with an int percent', () async {
      await repo.setCalendar('2026-12', 50);
      expect(await last(), {'month': '2026-12', 'percent': 50});
      expect((await last())['percent'], isA<int>());
    });

    test(
      'percent outside 0..100 and months out of range are refused',
      () async {
        for (final p in [-1, 101]) {
          await expectNothingEnqueued(() => repo.setCalendar('2026-12', p));
        }
        await expectNothingEnqueued(() => repo.setCalendar('2019-12', 50));
        await expectNothingEnqueued(() => repo.setCalendar('2027-03', 50));
        await expectNothingEnqueued(() => repo.setCalendar('2026-1', 50));
      },
    );

    test('0 is allowed (a holiday month) and shows in watchCalendar', () async {
      await repo.setCalendar('2026-12', 0);
      expect(await repo.watchCalendar().first, {'2026-12': 0});
    });

    test('100 removes the local row (a full month has none)', () async {
      await repo.setCalendar('2026-12', 50);
      await repo.setCalendar('2026-12', 100);
      expect(await repo.watchCalendar().first, isEmpty);
    });

    test(
      'an authoritative row is updated in place and keeps pending = 0',
      () async {
        await put('billing_calendar', calendarRowId('2026-12'), {
          'id': calendarRowId('2026-12'),
          'month': '2026-12',
          'percent': 25,
        });
        await repo.setCalendar('2026-12', 75);
        final row = (await db.query('billing_calendar')).single;
        expect(row[kPendingColumn], 0);
        expect(await repo.watchCalendar().first, {'2026-12': 75});
      },
    );

    test('a new row is pending and re-projection is idempotent', () async {
      await repo.setCalendar('2026-12', 50);
      var row = (await db.query('billing_calendar')).single;
      final cmd = (await outbox.pending()).single;
      expect(row[kPendingColumn], 1);
      expect(row[kPendingCommandColumn], cmd.commandId);
      await db.transaction(
        (tx) => kCommandSpecs['billing_calendar.set']!.applyLocal(
          tx,
          cmd.payloadMap,
          cmd.commandId,
        ),
      );
      row = (await db.query('billing_calendar')).single;
      expect(row[kPendingCommandColumn], cmd.commandId);
      expect(await db.query('billing_calendar'), hasLength(1));
    });
  });

  group('monthReport (online)', () {
    test('without a network layer it says so; nothing is invented', () async {
      await expectLater(
        repo.monthReport('2026-12'),
        throwsA(isA<MoneyReportException>()),
      );
    });
  });

  group('through the fake server', () {
    late Harness h;
    late FeedApplier applier;
    late MoneyRepository r;

    Future<({Harness h, FeedApplier a, MoneyRepository r})> device(
      FakeApi fake,
    ) async {
      final dev = await Harness.create(fake: fake, specs: kCommandSpecs);
      final a = FeedApplier(db: dev.db, api: dev.api, outbox: dev.outbox);
      final rr = MoneyRepository(
        db: dev.db,
        outbox: dev.outbox,
        profile: FakeProfileAccess(profileJson()),
        now: () => dev.fake.now,
      );
      return (h: dev, a: a, r: rr);
    }

    setUp(() async {
      final d = await device(FakeApi());
      h = d.h;
      applier = d.a;
      r = d.r;
    });
    tearDown(() => h.db.close());

    test(
      'two devices each collect 100.00 on a net of 150.00: one overpayment of 50.00',
      () async {
        final sid = newId();
        h.fake.seedEntity('students', {'id': sid, 'name': 'سلمى'});
        h.fake.seedEntity(
          'invoices',
          invoiceJson(sid, '2026-12', net: '150.00'),
        );
        final b = await device(h.fake);
        addTearDown(() => b.h.db.close());
        await applier.pullAll();
        await b.a.pullAll();

        await r.collect(studentId: sid, month: '2026-12', amount: '100');
        await b.r.collect(studentId: sid, month: '2026-12', amount: '100');
        await h.engine.flush();
        await b.h.engine.flush();
        await applier.pullAll();
        await b.a.pullAll();

        for (final repoX in [r, b.r]) {
          final open = await repoX.watchConflicts().first;
          expect(open, hasLength(1));
          expect(open.single.kind, MoneyConflictKind.overpayment);
          expect(open.single.amount, const Money(5000));
        }
        final inv = (await r.invoices(month: '2026-12')).single;
        expect(inv.row.collected, const Money(20000));
        expect(inv.pendingCollected, Money.zero);
        expect(await r.watchCredits().first, {
          sid: const Money(5000),
        }, reason: 'the excess became student credit');

        // Acknowledge on device A: the server resolves it, device B sees that.
        await r.resolveConflict(
          open0(await r.watchConflicts().first),
          ConflictAction.acknowledge,
        );
        await h.engine.flush();
        await applier.pullAll();
        await b.a.pullAll();
        expect(await r.watchConflicts().first, isEmpty);
        expect(await b.r.watchConflicts().first, isEmpty);
      },
    );

    test('refund the overpayment: credit.refund is accepted', () async {
      final sid = newId();
      h.fake.seedEntity('students', {'id': sid, 'name': 'سلمى'});
      h.fake.seedEntity('invoices', invoiceJson(sid, '2026-12', net: '150.00'));
      await applier.pullAll();
      await r.collect(studentId: sid, month: '2026-12', amount: '200');
      await h.engine.flush();
      await applier.pullAll();
      expect(await r.watchCredits().first, {sid: const Money(5000)});
      await r.refundCredit(studentId: sid, amount: '50');
      final report = await h.engine.flush();
      expect(report.applied, 1);
      await applier.pullAll();
      expect((await r.watchCredits().first)[sid] ?? Money.zero, Money.zero);
    });

    test(
      'cancelling an invoice with payments is rejected by the server (invoice_has_payments)',
      () async {
        final sid = newId();
        h.fake.seedEntity('students', {'id': sid, 'name': 'سلمى'});
        h.fake.seedEntity('invoices', invoiceJson(sid, '2026-12'));
        await applier.pullAll();
        await r.collect(studentId: sid, month: '2026-12', amount: '100');
        await h.engine.flush();
        await applier.pullAll();
        await r.cancelInvoice(studentId: sid, month: '2026-12');
        final report = await h.engine.flush();
        expect(report.rejected, 1);
        final log = [
          for (final l in await h.log())
            if (l['type'] == 'invoice.cancel') l,
        ];
        expect(log.single['code'], 'invoice_has_payments');
        expect(log.single['status'], 'rejected');
        expect(
          rejectionMessageAr(log.single['code'] as String?),
          'الفاتورة اللي عليها مدفوعات مبتتلغيش',
        );
      },
    );

    test(
      'a reopen built from the pulled feed voids nothing unseen (no conflict)',
      () async {
        final sid = newId();
        h.fake.seedEntity('students', {'id': sid, 'name': 'سلمى'});
        h.fake.seedEntity('invoices', invoiceJson(sid, '2026-12'));
        await applier.pullAll();
        await r.collect(studentId: sid, month: '2026-12', amount: '100');
        await h.engine.flush();
        await applier.pullAll();
        await r.collect(studentId: sid, month: '2026-12', amount: '25');
        // 100 confirmed + 25 still in the outbox: both are listed.
        final id = invoiceId(sid, '2026-12');
        final seen = await r.reopenSeen(id);
        expect(seen.eventIds, hasLength(2));
        expect(seen.collected, const Money(12500));
        await r.reopen(id, reason: 'تصحيح');
        expect((await h.engine.flush()).applied, 2);
        await applier.pullAll();
        final open = await r.watchConflicts().first;
        expect(open, isEmpty, reason: 'every voided event was listed');
        final inv = (await r.invoices(month: '2026-12')).single;
        expect(inv.row.collected, Money.zero);
      },
    );

    test(
      'a calendar change is applied and arrives back through the feed',
      () async {
        await r.setCalendar('2026-12', 50);
        expect((await h.engine.flush()).applied, 1);
        await applier.pullAll();
        expect(await r.watchCalendar().first, {'2026-12': 50});
      },
    );

    test('a rejected resolve is re-projected away (reset path)', () async {
      // The server has no such conflict: not_found, then resetAndPull.
      final id = _uuid(900);
      await h.db.insert(
        'money_conflicts',
        feedTableFor('money_conflicts')!.toRow(id, {
          'id': id,
          'studentId': _s1,
          'invoiceId': null,
          'kind': 'credit_overdrawn',
          'amount': '5.00',
          'paymentEventId': null,
          'status': 'open',
          'resolution': null,
          'resolvedBy': null,
          'resolvedAt': null,
          'acknowledgedAmount': null,
          'eventIds': null,
          'acknowledgedEventIds': null,
          'createdAt': '2026-12-01T09:00:00.000Z',
        }),
      );
      await r.resolveConflict(id, ConflictAction.acknowledge);
      expect(await r.watchConflicts().first, isEmpty);
      final report = await h.engine.flush();
      expect(report.rejected, 1);
      await applier.resetAndPull();
      expect(
        (await h.db.query('money_conflicts')),
        isEmpty,
        reason: 'the phantom row is wiped; the server never had it',
      );
    });
  });
}

String open0(List<MoneyConflictRow> rows) => rows.single.id;
