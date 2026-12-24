import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { invoiceId, restoreEventId } from '../../src/money/money-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('credit.apply / credit.refund / money_conflict.resolve', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const month = currentCairoMonth();
  const next = currentCairoMonth(1);
  const minutesAgo = (m: number) => new Date(Date.now() - m * 60_000).toISOString();
  const inAMinute = () => new Date(Date.now() + 60_000).toISOString();
  const one = async (token: string, c: CommandInput) => (await postCommands(app, token, [c])).body.results[0];
  const pay = (studentId: string, amount: string, opts: { month?: string; clientTs?: string } = {}) =>
    cmd('payment.record', { studentId, month: opts.month ?? month, amount }, { clientTs: opts.clientTs });
  /** `seen`: ids of the counted events the reopening device showed (R13 seenEventIds). */
  const reopen = (studentId: string, seenCollected: string, opts: { month?: string; clientTs?: string; seen?: string[] } = {}) =>
    cmd('payment.reopen', { studentId, month: opts.month ?? month, seenCollected, seenEventIds: opts.seen ?? [] }, { clientTs: opts.clientTs });
  const apply = (studentId: string, amount: string, m = next) => cmd('credit.apply', { studentId, month: m, amount });
  const refund = (studentId: string, amount: string, note?: string) => cmd('credit.refund', { studentId, amount, ...(note ? { note } : {}) });
  const resolve = (id: string, action: string) => cmd('money_conflict.resolve', { id, action });
  const balance = async () => (await tdb.owner.query('select balance from student_credits')).rows.map((r) => r.balance);
  const conflicts = async (kind: string) =>
    (
      await tdb.owner.query(
        'select id, amount, status, resolution, resolved_by, acknowledged_amount, event_ids, acknowledged_event_ids from money_conflicts where kind = $1 order by created_at, status',
        [kind],
      )
    ).rows;

  /** Review Focus 1: net 250.00, 250.00 taken by the teacher and again by his cashier → credit 250.00, one open overpayment conflict. */
  async function focus1() {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    const cashier = await staffSession(app, a.accessToken, { email: 'cashier@mail.com', role: 'cashier' });
    const payments = [pay(studentId, '250.00', { clientTs: minutesAgo(10) }), pay(studentId, '250.00', { clientTs: minutesAgo(9) })];
    for (const [i, p] of payments.entries()) {
      expect(await one(i === 0 ? a.accessToken : cashier, p)).toMatchObject({ status: 'applied' });
    }
    expect(await balance()).toEqual(['250.00']);
    return { a, studentId, paymentIds: payments.map((p) => p.commandId) };
  }

  it('credit.apply 250.00 to next month → paid via one credit event; credit 0.00; the overpayment conflict stays open; 1.00 more → insufficient_credit', async () => {
    const { a, studentId } = await focus1();
    const c = apply(studentId, '250.00');
    expect(await one(a.accessToken, c)).toEqual({
      commandId: c.commandId,
      status: 'applied',
      entityId: invoiceId(studentId, next),
      data: { status: 'paid', collected: '250.00', remaining: '0.00', overpaid: '0.00', counted: true },
    });
    expect(await invoiceOf(tdb, a.tenantId, studentId, next)).toMatchObject({ origin: 'manual', net: '250.00', collected: '250.00', status: 'paid' });
    const ev = await tdb.owner.query("select id, kind, amount, invoice_id, month, effective_ts <= received_at + interval '5 minutes' as clamped from payment_events where kind = 'credit'");
    expect(ev.rows).toEqual([{ id: c.commandId, kind: 'credit', amount: '250.00', invoice_id: invoiceId(studentId, next), month: next, clamped: true }]);
    expect(await balance()).toEqual(['0.00']);
    expect(await conflicts('overpayment')).toEqual([expect.objectContaining({ amount: '250.00', status: 'open' })]);
    const audit = await tdb.owner.query("select actor_id, entity, entity_id, data from audit_log where action = 'credit.applied'");
    expect(audit.rows).toEqual([
      {
        actor_id: a.userId,
        entity: 'invoice',
        entity_id: invoiceId(studentId, next),
        data: expect.objectContaining({
          studentId,
          month: next,
          creditEventId: c.commandId,
          amount: '250.00',
          balanceAfter: '0.00',
          counted: true,
          before: expect.objectContaining({ collected: '0.00', status: 'pending' }),
          after: expect.objectContaining({ collected: '250.00', status: 'paid' }),
        }),
      },
    ]);

    expect(await one(a.accessToken, apply(studentId, '1.00', currentCairoMonth(2)))).toMatchObject({ status: 'rejected', code: 'insufficient_credit' });
    expect(await tdb.owner.query("select 1 from payment_events where kind = 'credit'")).toMatchObject({ rowCount: 1 });
  });

  it('credit.apply above the target remaining → exceeds_remaining; an unbillable month → not_billable; month range → validation_failed', async () => {
    const { a, studentId } = await focus1();
    expect(await one(a.accessToken, apply(studentId, '250.01'))).toMatchObject({ status: 'rejected', code: 'insufficient_credit' });
    // Nobody has said yet that it was paid twice, so it is not spent by itself; by hand it is, and no more than what is left.
    expect(await one(a.accessToken, pay(studentId, '100.00', { month: next }))).toMatchObject({ status: 'applied', data: { remaining: '150.00' } });
    expect(await one(a.accessToken, apply(studentId, '150.01'))).toMatchObject({ status: 'rejected', code: 'exceeds_remaining' });
    expect(await one(a.accessToken, apply(studentId, '150.00'))).toMatchObject({ status: 'applied', data: { status: 'paid', remaining: '0.00' } });
    expect(await invoiceOf(tdb, a.tenantId, studentId, next)).toMatchObject({ status: 'paid', collected: '250.00' });
    expect(await balance()).toEqual(['100.00']);
    expect(await one(a.accessToken, apply(studentId, '0.01'))).toMatchObject({ status: 'rejected', code: 'exceeds_remaining' });

    const holiday = currentCairoMonth(2);
    expect(await one(a.accessToken, cmd('billing_calendar.set', { month: holiday, percent: 0 }))).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, apply(studentId, '10.00', holiday))).toMatchObject({ status: 'rejected', code: 'not_billable' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, holiday)).toBeUndefined();
    expect(await one(a.accessToken, apply(studentId, '10.00', currentCairoMonth(3)))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, apply(studentId, '0'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
  });

  it('M2: a credit.apply older than the target invoice\'s latest reopen is stored but not counted (counted: false); the credit stays', async () => {
    const { a, studentId } = await focus1();
    // Taken off by hand, so it does not come back by itself.
    const first = cmd('credit.apply', { studentId, month: next, amount: '250.00' }, { clientTs: minutesAgo(8) });
    expect(await one(a.accessToken, first)).toMatchObject({ status: 'applied', data: { status: 'paid' } });
    expect(await one(a.accessToken, reopen(studentId, '250.00', { month: next, seen: [first.commandId] }))).toMatchObject({ status: 'applied' });
    const c = cmd('credit.apply', { studentId, month: next, amount: '100.00' }, { clientTs: minutesAgo(5) });
    expect(await one(a.accessToken, c)).toEqual({
      commandId: c.commandId,
      status: 'applied',
      entityId: invoiceId(studentId, next),
      data: { status: 'pending', collected: '0.00', remaining: '250.00', overpaid: '0.00', counted: false },
    });
    expect(await tdb.owner.query("select 1 from payment_events where kind = 'credit'")).toMatchObject({ rowCount: 2 });
    expect(await balance()).toEqual(['250.00']);
    // A credit is never a voided_payment conflict (it simply stays in the balance).
    expect(await tdb.owner.query("select 1 from money_conflicts where kind = 'voided_payment'")).toMatchObject({ rowCount: 0 });
    expect((await tdb.owner.query("select data from audit_log where action = 'credit.applied' and data->>'creditEventId' = $1", [c.commandId])).rows).toEqual([
      { data: expect.objectContaining({ counted: false, balanceAfter: '250.00' }) },
    ]);
  });

  it('M5: credit.apply / credit.refund above 1,000,000.00 → validation_failed', async () => {
    const { a, studentId } = await focus1();
    expect(await one(a.accessToken, apply(studentId, '1000000.01'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, refund(studentId, '1000000.01'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, refund(studentId, '1000000.00'))).toMatchObject({ status: 'rejected', code: 'insufficient_credit' });
  });

  it('credit.refund 100.00 of 250.00 → balance 150.00 and one refund event without invoice; 200.00 → insufficient_credit', async () => {
    const { a, studentId } = await focus1();
    const r = refund(studentId, '100.00', ' cash back ');
    expect(await one(a.accessToken, r)).toEqual({ commandId: r.commandId, status: 'applied', entityId: studentId, data: { balance: '150.00' } });
    expect(await balance()).toEqual(['150.00']);
    const ev = await tdb.owner.query("select id, amount, invoice_id, month, note, method from payment_events where kind = 'refund'");
    expect(ev.rows).toEqual([{ id: r.commandId, amount: '100.00', invoice_id: null, month: null, note: 'cash back', method: null }]);
    const audit = await tdb.owner.query("select entity, entity_id, data from audit_log where action = 'credit.refunded'");
    expect(audit.rows).toEqual([
      { entity: 'student', entity_id: studentId, data: { studentId, refundEventId: r.commandId, amount: '100.00', note: 'cash back', balanceBefore: '250.00', balanceAfter: '150.00' } },
    ]);

    expect(await one(a.accessToken, refund(studentId, '200.00'))).toMatchObject({ status: 'rejected', code: 'insufficient_credit' });
    expect(await one(a.accessToken, refund(studentId, '150.00'))).toMatchObject({ status: 'applied', data: { balance: '0.00' } });
    expect(await one(a.accessToken, refund(studentId, '0.01'))).toMatchObject({ status: 'rejected', code: 'insufficient_credit' });
    expect(await one(a.accessToken, cmd('credit.refund', { studentId, amount: '1.00', note: 'x'.repeat(501) }))).toMatchObject({
      status: 'rejected',
      code: 'validation_failed',
    });
  });

  it('credit overdrawn: apply 250.00, then reopen the source (seen 500.00) → source 0.00, balance -250.00, one open credit_overdrawn 250.00', async () => {
    const { a, studentId, paymentIds } = await focus1();
    expect(await one(a.accessToken, apply(studentId, '250.00'))).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, reopen(studentId, '500.00', { seen: paymentIds }))).toMatchObject({ status: 'applied', data: { collected: '0.00', status: 'pending' } });
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '0.00', overpaid: '0.00' });
    expect(await balance()).toEqual(['-250.00']);
    expect(await conflicts('credit_overdrawn')).toEqual([expect.objectContaining({ amount: '250.00', status: 'open' })]);
    // The source no longer overpays: its overpayment conflict cleared; the reopen saw all it voided.
    expect(await conflicts('overpayment')).toEqual([expect.objectContaining({ status: 'resolved', resolution: 'cleared' })]);
    expect(await conflicts('voided_payment')).toEqual([]);
    expect(await one(a.accessToken, refund(studentId, '1.00'))).toMatchObject({ status: 'rejected', code: 'insufficient_credit' });

    // R9 for the student-level kind: acknowledged at 250.00; an unchanged deficit stays resolved.
    const [overdrawn] = await conflicts('credit_overdrawn');
    expect(await one(a.accessToken, resolve(overdrawn.id, 'acknowledge'))).toMatchObject({ status: 'applied', data: { invoiceId: null } });
    expect(await one(a.accessToken, pay(studentId, '100.00'))).toMatchObject({ status: 'applied', data: { collected: '100.00' } });
    expect(await balance()).toEqual(['-250.00']);
    expect(await conflicts('credit_overdrawn')).toEqual([expect.objectContaining({ status: 'resolved', resolution: 'acknowledged', acknowledged_amount: '250.00' })]);
    // Paying the source above its net shrinks the deficit to 200.00: the watermark follows it down.
    expect(await one(a.accessToken, pay(studentId, '200.00'))).toMatchObject({ status: 'applied', data: { overpaid: '50.00' } });
    expect(await balance()).toEqual(['-200.00']);
    expect(await conflicts('credit_overdrawn')).toEqual([expect.objectContaining({ status: 'resolved', acknowledged_amount: '200.00' })]);
  });

  /** Review Focus 2 state (net 300.00): P0, P1, late reopen R (seen 100.00), then P2 older than R → voided_payment 50.00. */
  async function focus2() {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '300.00' });
    const day1 = new Date(Date.now() - 2 * 86_400_000).toISOString().slice(0, 10);
    const at = (hhmm: string) => `${day1}T${hhmm}:00.000Z`;
    const P0 = pay(studentId, '100.00', { clientTs: at('09:00') });
    const P1 = pay(studentId, '200.00', { clientTs: at('12:00') });
    const P2 = pay(studentId, '50.00', { clientTs: at('09:30') });
    for (const c of [P0, P1, reopen(studentId, '100.00', { clientTs: at('10:00'), seen: [P0.commandId] }), P2]) {
      expect(await one(a.accessToken, c)).toMatchObject({ status: 'applied' });
    }
    const [conflict] = await conflicts('voided_payment');
    expect(conflict).toMatchObject({ amount: '50.00', status: 'open', event_ids: [P2.commandId] });
    return { a, studentId, at, conflictId: conflict.id as string, P0: P0.commandId, P1: P1.commandId, P2: P2.commandId };
  }

  it('restore_payment on the Review Focus 2 voided_payment → one restore event for P2 (50.00); conflict resolved payment_restored and stays resolved', async () => {
    const { a, studentId, conflictId, P2 } = await focus2();
    const c = resolve(conflictId, 'restore_payment');
    const restoreId = restoreEventId(c.commandId, P2);
    expect(await one(a.accessToken, c)).toEqual({
      commandId: c.commandId,
      status: 'applied',
      entityId: conflictId,
      data: { status: 'resolved', resolution: 'payment_restored', invoiceId: invoiceId(studentId, month), restoredPaymentEventIds: [restoreId] },
    });
    const ev = await tdb.owner.query(
      "select kind, amount, method, note, restores_event_id, client_ts = effective_ts as same_ts, effective_ts >= (select last_reopen_ts from invoices where id = invoice_id) as counted from payment_events where id = $1",
      [restoreId],
    );
    expect(ev.rows).toEqual([{ kind: 'payment', amount: '50.00', method: 'restore', note: `restored ${conflictId}`, restores_event_id: P2, same_ts: true, counted: true }]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '250.00', status: 'partial' });
    // R13: P2 is restored, so nothing is left to flag; voided_payment never carries a numeric watermark.
    expect(await conflicts('voided_payment')).toEqual([
      {
        id: conflictId,
        amount: '50.00',
        status: 'resolved',
        resolution: 'payment_restored',
        resolved_by: a.userId,
        acknowledged_amount: null,
        event_ids: [P2],
        acknowledged_event_ids: null,
      },
    ]);
    const audit = await tdb.owner.query("select entity_id, data from audit_log where action = 'money_conflict.resolved'");
    expect(audit.rows).toEqual([
      {
        entity_id: conflictId,
        data: expect.objectContaining({
          kind: 'voided_payment',
          resolution: 'payment_restored',
          amount: '50.00',
          eventIds: [P2],
          restoredAmount: '50.00',
          restoredPaymentEventIds: [restoreId],
          before: { gross: '300.00', discount: '0.00', net: '300.00', collected: '200.00', status: 'partial' },
          after: { gross: '300.00', discount: '0.00', net: '300.00', collected: '250.00', status: 'partial' },
        }),
      },
    ]);
    // (d) the feed carries the restore event with method 'restore' and its pointer.
    const feed = await request(app.getHttpServer()).get('/sync/changes?after=0&limit=1000').set({ Authorization: `Bearer ${a.accessToken}` });
    expect(feed.body.changes.find((x: { id: string }) => x.id === restoreId)).toMatchObject({
      entity: 'payment_events',
      data: { kind: 'payment', method: 'restore', amount: '50.00', restoresEventId: P2 },
    });

    // Another payment recomputes the invoice: still no new voided_payment conflict.
    expect(await one(a.accessToken, pay(studentId, '10.00'))).toMatchObject({ status: 'applied', data: { collected: '260.00' } });
    expect(await conflicts('voided_payment')).toHaveLength(1);

    expect(await one(a.accessToken, resolve(conflictId, 'restore_payment'))).toMatchObject({ status: 'rejected', code: 'conflict_not_open' });
    expect(await one(a.accessToken, resolve(conflictId, 'acknowledge'))).toMatchObject({ status: 'rejected', code: 'conflict_not_open' });
  });

  it('R13: restore → a late payment older than the reopen → the second restore re-adds only that event (20.00)', async () => {
    const { a, studentId, at, conflictId } = await focus2();
    expect(await one(a.accessToken, resolve(conflictId, 'restore_payment'))).toMatchObject({ status: 'applied' });
    const P3 = pay(studentId, '20.00', { clientTs: at('09:45') });
    expect(await one(a.accessToken, P3)).toMatchObject({ status: 'applied', data: { collected: '250.00' } });
    const rows = await conflicts('voided_payment');
    expect(rows).toEqual([
      expect.objectContaining({ id: conflictId, status: 'resolved' }),
      expect.objectContaining({ amount: '20.00', status: 'open', event_ids: [P3.commandId] }),
    ]);
    const c = resolve(rows[1].id, 'restore_payment');
    expect(await one(a.accessToken, c)).toMatchObject({ status: 'applied', data: { resolution: 'payment_restored' } });
    expect((await tdb.owner.query('select amount from payment_events where id = $1', [restoreEventId(c.commandId, P3.commandId)])).rows).toEqual([{ amount: '20.00' }]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '270.00' });
    expect(await tdb.owner.query("select 1 from money_conflicts where kind = 'voided_payment' and status = 'open'")).toMatchObject({ rowCount: 0 });
  });

  it('R13: a later reopen that saw a restore voids it knowingly; one that did not see it flags the restore event once', async () => {
    const { a, studentId, conflictId, P1, P2 } = await focus2();
    const r1 = resolve(conflictId, 'restore_payment');
    expect(await one(a.accessToken, r1)).toMatchObject({ status: 'applied' });
    // Saw everything counted (P1 + the restore of P2): no conflict.
    // Reopen times are set ahead (clamped to +5 min) so they follow the server-stamped restore whatever the DB clock skew.
    expect(
      await one(a.accessToken, reopen(studentId, '250.00', { clientTs: inAMinute(), seen: [P1, restoreEventId(r1.commandId, P2)] })),
    ).toMatchObject({ status: 'applied', data: { collected: '0.00' } });
    expect(await tdb.owner.query("select 1 from money_conflicts where kind = 'voided_payment' and status = 'open'")).toMatchObject({ rowCount: 0 });

    // A second student: the reopen saw P1 only, so the restore event is voided unseen → exactly its 50.00.
    const { studentId: s2 } = await seedBillableStudent(app, a.accessToken, { price: '300.00' });
    const day1 = new Date(Date.now() - 2 * 86_400_000).toISOString().slice(0, 10);
    const t = (hhmm: string) => `${day1}T${hhmm}:00.000Z`;
    const q0 = pay(s2, '100.00', { clientTs: t('09:00') });
    const q1 = pay(s2, '200.00', { clientTs: t('12:00') });
    const q2 = pay(s2, '50.00', { clientTs: t('09:30') });
    for (const c of [q0, q1, reopen(s2, '100.00', { clientTs: t('10:00'), seen: [q0.commandId] }), q2]) {
      expect(await one(a.accessToken, c)).toMatchObject({ status: 'applied' });
    }
    const open2 = (await tdb.owner.query("select id from money_conflicts where student_id = $1 and kind = 'voided_payment' and status = 'open'", [s2])).rows;
    const r2 = resolve(open2[0].id, 'restore_payment');
    expect(await one(a.accessToken, r2)).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, reopen(s2, '200.00', { clientTs: inAMinute(), seen: [q1.commandId] }))).toMatchObject({ status: 'applied', data: { collected: '0.00' } });
    const again = (await tdb.owner.query("select id, amount, event_ids from money_conflicts where student_id = $1 and kind = 'voided_payment' and status = 'open'", [s2])).rows;
    expect(again).toEqual([{ id: expect.any(String), amount: '50.00', event_ids: [restoreEventId(r2.commandId, q2.commandId)] }]);
    expect(await one(a.accessToken, resolve(again[0].id, 'restore_payment'))).toMatchObject({ status: 'applied' });
    expect(await invoiceOf(tdb, a.tenantId, s2, month)).toMatchObject({ collected: '50.00' });
  });

  it('R12/R13: voided credit is never restored as cash: Σ(collected − overpaid) + credit balance + refunds = cash received', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    const invariant = async () => {
      const { rows } = await tdb.owner.query(
        `select (select coalesce(sum(collected - overpaid), 0) from invoices where student_id = $1)
              + coalesce((select balance from student_credits where student_id = $1), 0)
              + (select coalesce(sum(amount), 0) from payment_events where student_id = $1 and kind = 'refund') as held`,
        [studentId],
      );
      return rows[0].held as string;
    };
    // 500.00 cash on a 250.00 month → 250.00 credit; next month: 100.00 cash, and 150.00 of the credit by itself.
    for (const c of [pay(studentId, '250.00', { clientTs: minutesAgo(20) }), pay(studentId, '250.00', { clientTs: minutesAgo(19) })]) {
      expect(await one(a.accessToken, c)).toMatchObject({ status: 'applied' });
    }
    expect(await one(a.accessToken, pay(studentId, '100.00', { month: next, clientTs: minutesAgo(18) }))).toMatchObject({ status: 'applied' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, next)).toMatchObject({ status: 'paid', collected: '250.00' });
    expect(await balance()).toEqual(['100.00']);
    expect(await invariant()).toBe('600.00');

    // A reopen of next month that saw nothing voids 100.00 cash + 150.00 credit: only the cash is a conflict, and the credit, now the
    // whole 250.00, pays the month again.
    expect(await one(a.accessToken, reopen(studentId, '0.00', { month: next, clientTs: inAMinute() }))).toMatchObject({ status: 'applied', data: { collected: '0.00' } });
    expect(await invoiceOf(tdb, a.tenantId, studentId, next)).toMatchObject({ status: 'paid', collected: '250.00' });
    expect(await balance()).toEqual(['0.00']);
    const [v] = await conflicts('voided_payment');
    expect(v).toMatchObject({ amount: '100.00', status: 'open' });
    // The 100.00 cash voided unseen is exactly what the conflict reports missing.
    expect(await invariant()).toBe('500.00');
    expect(await one(a.accessToken, resolve(v.id, 'restore_payment'))).toMatchObject({ status: 'applied' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, next)).toMatchObject({ collected: '350.00', overpaid: '100.00' });
    expect(await balance()).toEqual(['100.00']);
    expect(await invariant()).toBe('600.00');

    // A credit-only void raises no voided_payment at all (the credit is back in the balance), and what was taken off by hand stays off.
    const third = currentCairoMonth(2);
    const last = cmd('credit.apply', { studentId, month: third, amount: '100.00' }, { clientTs: minutesAgo(5) });
    expect(await one(a.accessToken, last)).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, reopen(studentId, '100.00', { month: third, seen: [last.commandId] }))).toMatchObject({ status: 'applied' });
    expect(await tdb.owner.query("select 1 from money_conflicts where kind = 'voided_payment' and status = 'open'")).toMatchObject({ rowCount: 0 });
    expect(await balance()).toEqual(['100.00']);
    expect(await invariant()).toBe('600.00');
  });

  it('R13: acknowledging stores the event ids; a later reopen voiding P1 unseen opens a conflict for P1 only (not the acknowledged P2)', async () => {
    const { a, studentId, conflictId, P1, P2 } = await focus2();
    expect(await one(a.accessToken, resolve(conflictId, 'acknowledge'))).toMatchObject({ status: 'applied', data: { resolution: 'acknowledged', restoredPaymentEventIds: [] } });
    expect(await conflicts('voided_payment')).toEqual([
      expect.objectContaining({ id: conflictId, status: 'resolved', acknowledged_amount: null, acknowledged_event_ids: [P2] }),
    ]);
    // A reopen now that saw nothing: it voids P1 (200.00) unseen; P2 stays acknowledged.
    expect(await one(a.accessToken, reopen(studentId, '0.00'))).toMatchObject({ status: 'applied', data: { collected: '0.00' } });
    const rows = await conflicts('voided_payment');
    expect(rows).toEqual([
      expect.objectContaining({ id: conflictId, status: 'resolved', resolution: 'acknowledged' }),
      expect.objectContaining({ amount: '200.00', status: 'open', resolution: null, acknowledged_amount: null, event_ids: [P1] }),
    ]);
  });

  it('acknowledge an overpayment: stays resolved at the same amount, re-opens when the overpayment grows; restore_payment on it → validation_failed', async () => {
    const { a, studentId } = await focus1();
    const [over] = await conflicts('overpayment');
    expect(await one(a.accessToken, resolve(over.id, 'restore_payment'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await conflicts('overpayment')).toEqual([expect.objectContaining({ status: 'open' })]);

    const c = resolve(over.id, 'acknowledge');
    expect(await one(a.accessToken, c)).toEqual({
      commandId: c.commandId,
      status: 'applied',
      entityId: over.id,
      data: { status: 'resolved', resolution: 'acknowledged', invoiceId: invoiceId(studentId, month), restoredPaymentEventIds: [] },
    });
    expect(await tdb.owner.query("select 1 from payment_events where note like 'restored %'")).toMatchObject({ rowCount: 0 });
    expect(await conflicts('overpayment')).toEqual([expect.objectContaining({ id: over.id, status: 'resolved', acknowledged_amount: '250.00' })]);
    expect(await one(a.accessToken, pay(studentId, '0.50'))).toMatchObject({ status: 'applied', data: { overpaid: '250.50' } });
    expect(await conflicts('overpayment')).toEqual([
      expect.objectContaining({ id: over.id, status: 'resolved', resolution: 'acknowledged' }),
      expect.objectContaining({ amount: '250.50', status: 'open' }),
    ]);
  });

  it('rejections: unknown or foreign conflict → identical not_found; bad action → validation_failed; an assistant without edit_invoices → forbidden', async () => {
    const { a, studentId } = await focus1();
    const [over] = await conflicts('overpayment');
    const b = await signupTeacher(app, 'b@mail.com');
    const bs = await seedBillableStudent(app, b.accessToken, { price: '10.00' });
    const bc = await staffSession(app, b.accessToken, { email: 'bc@mail.com', role: 'cashier' });
    for (const who of [b.accessToken, bc]) expect(await one(who, pay(bs.studentId, '10.00'))).toMatchObject({ status: 'applied' });
    const foreignId = (await tdb.owner.query("select id from money_conflicts where tenant_id = $1 and kind = 'overpayment'", [b.tenantId])).rows[0].id;
    const strip = (r: Record<string, unknown>) => ({ ...r, commandId: undefined });
    const foreign = await one(a.accessToken, resolve(foreignId, 'acknowledge'));
    const random = await one(a.accessToken, resolve(randomUUID(), 'acknowledge'));
    expect(foreign).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect(JSON.stringify(strip(foreign))).toBe(JSON.stringify(strip(random)));
    expect(await one(a.accessToken, resolve(over.id, 'dismiss'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, apply(bs.studentId, '1.00'))).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect(await one(a.accessToken, refund(bs.studentId, '1.00'))).toMatchObject({ status: 'rejected', code: 'not_found' });

    // The assistant preset includes edit_invoices; this one is created without it.
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant', permissions: ['view_invoices', 'view_payments', 'collect_payments'] });
    for (const c of [apply(studentId, '1.00'), refund(studentId, '1.00'), resolve(over.id, 'acknowledge')]) {
      expect(await one(assistant, c)).toMatchObject({ status: 'rejected', code: 'forbidden' });
    }
    const editor = await staffSession(app, a.accessToken, { email: 'ed@mail.com', role: 'cashier', permissions: ['view_invoices', 'edit_invoices'] });
    expect(await one(editor, refund(studentId, '1.00'))).toMatchObject({ status: 'applied' });
  });
});
