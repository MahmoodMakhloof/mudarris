import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { loadEnv } from '../../src/config/env';
import { invoiceId } from '../../src/money/money-ids';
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
  });
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  });
  beforeEach(async () => {
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const month = currentCairoMonth();
  const next = currentCairoMonth(1);
  const minutesAgo = (m: number) => new Date(Date.now() - m * 60_000).toISOString();
  const one = async (token: string, c: CommandInput) => (await postCommands(app, token, [c])).body.results[0];
  const pay = (studentId: string, amount: string, opts: { month?: string; clientTs?: string } = {}) =>
    cmd('payment.record', { studentId, month: opts.month ?? month, amount }, { clientTs: opts.clientTs });
  const reopen = (studentId: string, seenCollected: string, opts: { month?: string; clientTs?: string } = {}) =>
    cmd('payment.reopen', { studentId, month: opts.month ?? month, seenCollected }, { clientTs: opts.clientTs });
  const apply = (studentId: string, amount: string, m = next) => cmd('credit.apply', { studentId, month: m, amount });
  const refund = (studentId: string, amount: string, note?: string) => cmd('credit.refund', { studentId, amount, ...(note ? { note } : {}) });
  const resolve = (id: string, action: string) => cmd('money_conflict.resolve', { id, action });
  const balance = async () => (await tdb.owner.query('select balance from student_credits')).rows.map((r) => r.balance);
  const conflicts = async (kind: string) =>
    (
      await tdb.owner.query(
        'select id, amount, status, resolution, resolved_by, acknowledged_amount from money_conflicts where kind = $1 order by created_at, status',
        [kind],
      )
    ).rows;

  /** Review Focus 1: net 250.00, two payments of 250.00 → credit 250.00, one open overpayment conflict. */
  async function focus1() {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    for (const p of [pay(studentId, '250.00', { clientTs: minutesAgo(10) }), pay(studentId, '250.00', { clientTs: minutesAgo(9) })]) {
      expect(await one(a.accessToken, p)).toMatchObject({ status: 'applied' });
    }
    expect(await balance()).toEqual(['250.00']);
    return { a, studentId };
  }

  it('credit.apply 250.00 to next month → paid via one credit event; credit 0.00; the overpayment conflict stays open; 1.00 more → insufficient_credit', async () => {
    const { a, studentId } = await focus1();
    const c = apply(studentId, '250.00');
    expect(await one(a.accessToken, c)).toEqual({
      commandId: c.commandId,
      status: 'applied',
      entityId: invoiceId(studentId, next),
      data: { status: 'paid', collected: '250.00', remaining: '0.00', overpaid: '0.00' },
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
    expect(await one(a.accessToken, pay(studentId, '100.00', { month: next }))).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, apply(studentId, '150.01'))).toMatchObject({ status: 'rejected', code: 'exceeds_remaining' });
    expect(await one(a.accessToken, apply(studentId, '150.00'))).toMatchObject({ status: 'applied', data: { status: 'paid', remaining: '0.00' } });
    expect(await balance()).toEqual(['100.00']);

    const holiday = currentCairoMonth(2);
    expect(await one(a.accessToken, cmd('billing_calendar.set', { month: holiday, percent: 0 }))).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, apply(studentId, '10.00', holiday))).toMatchObject({ status: 'rejected', code: 'not_billable' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, holiday)).toBeUndefined();
    expect(await one(a.accessToken, apply(studentId, '10.00', currentCairoMonth(3)))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, apply(studentId, '0'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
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
    const { a, studentId } = await focus1();
    expect(await one(a.accessToken, apply(studentId, '250.00'))).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, reopen(studentId, '500.00'))).toMatchObject({ status: 'applied', data: { collected: '0.00', status: 'pending' } });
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
    for (const c of [
      pay(studentId, '100.00', { clientTs: at('09:00') }),
      pay(studentId, '200.00', { clientTs: at('12:00') }),
      reopen(studentId, '100.00', { clientTs: at('10:00') }),
      pay(studentId, '50.00', { clientTs: at('09:30') }),
    ]) {
      expect(await one(a.accessToken, c)).toMatchObject({ status: 'applied' });
    }
    const [conflict] = await conflicts('voided_payment');
    expect(conflict).toMatchObject({ amount: '50.00', status: 'open' });
    return { a, studentId, conflictId: conflict.id as string };
  }

  it('restore_payment on the Review Focus 2 voided_payment → a new counted 50.00 event; conflict resolved payment_restored and stays resolved', async () => {
    const { a, studentId, conflictId } = await focus2();
    const c = resolve(conflictId, 'restore_payment');
    expect(await one(a.accessToken, c)).toEqual({
      commandId: c.commandId,
      status: 'applied',
      entityId: conflictId,
      data: { status: 'resolved', resolution: 'payment_restored', invoiceId: invoiceId(studentId, month), restoredPaymentEventId: c.commandId },
    });
    const ev = await tdb.owner.query(
      "select kind, amount, note, client_ts = effective_ts as same_ts, effective_ts >= (select last_reopen_ts from invoices where id = invoice_id) as counted from payment_events where id = $1",
      [c.commandId],
    );
    expect(ev.rows).toEqual([{ kind: 'payment', amount: '50.00', note: `restored ${conflictId}`, same_ts: true, counted: true }]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '250.00', status: 'partial' });
    // R9: the derived amount (still 50.00: the reopen still voided P2 unseen) does not re-open it.
    expect(await conflicts('voided_payment')).toEqual([
      { id: conflictId, amount: '50.00', status: 'resolved', resolution: 'payment_restored', resolved_by: a.userId, acknowledged_amount: '50.00' },
    ]);
    const audit = await tdb.owner.query("select entity_id, data from audit_log where action = 'money_conflict.resolved'");
    expect(audit.rows).toEqual([
      {
        entity_id: conflictId,
        data: expect.objectContaining({ kind: 'voided_payment', resolution: 'payment_restored', amount: '50.00', restoredPaymentEventId: c.commandId }),
      },
    ]);

    // Another payment recomputes the invoice: still no new voided_payment conflict.
    expect(await one(a.accessToken, pay(studentId, '10.00'))).toMatchObject({ status: 'applied', data: { collected: '260.00' } });
    expect(await conflicts('voided_payment')).toHaveLength(1);

    expect(await one(a.accessToken, resolve(conflictId, 'restore_payment'))).toMatchObject({ status: 'rejected', code: 'conflict_not_open' });
    expect(await one(a.accessToken, resolve(conflictId, 'acknowledge'))).toMatchObject({ status: 'rejected', code: 'conflict_not_open' });
  });

  it('R9: a later reopen voiding more unseen money re-opens voided_payment only for growth beyond the acknowledged amount', async () => {
    const { a, studentId, conflictId } = await focus2();
    expect(await one(a.accessToken, resolve(conflictId, 'acknowledge'))).toMatchObject({ status: 'applied', data: { resolution: 'acknowledged' } });
    expect(await conflicts('voided_payment')).toEqual([expect.objectContaining({ id: conflictId, status: 'resolved', acknowledged_amount: '50.00' })]);
    // A reopen now that saw 0.00 of the 200.00 it voids: the unseen total grows 50.00 → 250.00.
    expect(await one(a.accessToken, reopen(studentId, '0.00'))).toMatchObject({ status: 'applied', data: { collected: '0.00' } });
    const rows = await conflicts('voided_payment');
    expect(rows).toEqual([
      expect.objectContaining({ id: conflictId, status: 'resolved', resolution: 'acknowledged' }),
      expect.objectContaining({ amount: '250.00', status: 'open', resolution: null, acknowledged_amount: null }),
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
      data: { status: 'resolved', resolution: 'acknowledged', invoiceId: invoiceId(studentId, month), restoredPaymentEventId: null },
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
    expect(await one(b.accessToken, pay(bs.studentId, '20.00'))).toMatchObject({ status: 'applied' });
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
