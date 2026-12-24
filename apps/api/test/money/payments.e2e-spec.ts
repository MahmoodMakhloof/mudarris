import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { addMonths } from '../../src/common/dates';
import { loadEnv } from '../../src/config/env';
import { calendarRowId, invoiceId } from '../../src/money/money-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('payment.record / payment.reopen', () => {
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
  const one = async (token: string, c: CommandInput) => (await postCommands(app, token, [c])).body.results[0];
  const pay = (studentId: string, amount: string, opts: { month?: string; clientTs?: string; commandId?: string; method?: string } = {}) =>
    cmd(
      'payment.record',
      { studentId, month: opts.month ?? month, amount, ...(opts.method ? { method: opts.method } : {}) },
      { clientTs: opts.clientTs, commandId: opts.commandId },
    );
  /** `seen`: the counted events the reopening device showed (R13 seenEventIds). */
  const reopen = (studentId: string, seenCollected: string, opts: { month?: string; clientTs?: string; seen?: CommandInput[] } = {}) =>
    cmd(
      'payment.reopen',
      { studentId, month: opts.month ?? month, seenCollected, seenEventIds: (opts.seen ?? []).map((c) => c.commandId) },
      { clientTs: opts.clientTs },
    );
  const lastSeq = async (tenantId: string) => Number((await tdb.owner.query('select last_seq from tenant_sync_state where tenant_id = $1', [tenantId])).rows[0]?.last_seq ?? 0);
  const count = async (q: string, params: unknown[] = []) => (await tdb.owner.query(`select count(*)::int as n from (${q}) x`, params)).rows[0].n as number;
  const conflicts = async (kind: string) =>
    (await tdb.owner.query('select amount, payment_event_id, status from money_conflicts where kind = $1 order by created_at', [kind])).rows;

  async function teacher(email = 'a@mail.com', price = '250.00') {
    const a = await signupTeacher(app, email);
    const s = await seedBillableStudent(app, a.accessToken, { price });
    return { a, ...s };
  }

  it('records payments: 100.00 → partial (remaining 150.00), one event and an audit row; then 150.00 → paid', async () => {
    const { a, studentId } = await teacher();
    const p1 = pay(studentId, '100.00');
    const r1 = await one(a.accessToken, p1);
    expect(r1).toEqual({
      commandId: p1.commandId,
      status: 'applied',
      entityId: invoiceId(studentId, month),
      data: { status: 'partial', collected: '100.00', remaining: '150.00', overpaid: '0.00' },
    });
    const events = await tdb.owner.query('select id, kind, amount, method, month, invoice_id, actor_id from payment_events');
    expect(events.rows).toEqual([
      { id: p1.commandId, kind: 'payment', amount: '100.00', method: 'cash', month, invoice_id: invoiceId(studentId, month), actor_id: a.userId },
    ]);
    const audit = await tdb.owner.query("select actor_type, actor_id, entity_id, data from audit_log where action = 'payment.recorded'");
    expect(audit.rows).toEqual([
      {
        actor_type: 'staff',
        actor_id: a.userId,
        entity_id: invoiceId(studentId, month),
        data: expect.objectContaining({
          paymentEventId: p1.commandId,
          amount: '100.00',
          before: { gross: '250.00', discount: '0.00', net: '250.00', collected: '0.00', status: 'pending' },
          after: { gross: '250.00', discount: '0.00', net: '250.00', collected: '100.00', status: 'partial' },
        }),
      },
    ]);

    const r2 = await one(a.accessToken, pay(studentId, '150.00', { method: 'instapay' }));
    expect(r2).toMatchObject({ status: 'applied', data: { status: 'paid', collected: '250.00', remaining: '0.00', overpaid: '0.00' } });
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ status: 'paid', collected: '250.00' });
  });

  it('a payment for a month with no invoice creates it with origin payment and the billed net', async () => {
    const { a, studentId } = await teacher();
    const next = currentCairoMonth(1);
    expect(await invoiceOf(tdb, a.tenantId, studentId, next)).toBeUndefined();
    expect(await one(a.accessToken, pay(studentId, '50.00', { month: next }))).toMatchObject({ status: 'applied', entityId: invoiceId(studentId, next) });
    expect(await invoiceOf(tdb, a.tenantId, studentId, next)).toMatchObject({ origin: 'payment', net: '250.00', collected: '50.00', status: 'partial' });
  });

  it('a payment for a holiday (unbillable) month is accepted: net 0.00, all of it credit, and nothing to review', async () => {
    const { a, studentId } = await teacher();
    const holiday = currentCairoMonth(1);
    await tdb.owner.query('insert into billing_calendar(id, tenant_id, month, percent) values ($1, $2, $3, 0)', [calendarRowId(holiday), a.tenantId, holiday]);
    expect(await one(a.accessToken, pay(studentId, '200.00', { month: holiday }))).toMatchObject({
      status: 'applied',
      data: { status: 'paid', collected: '200.00', remaining: '0.00', overpaid: '200.00' },
    });
    expect(await invoiceOf(tdb, a.tenantId, studentId, holiday)).toMatchObject({ net: '0.00', overpaid: '200.00' });
    expect((await tdb.owner.query('select balance from student_credits')).rows).toEqual([{ balance: '200.00' }]);
    expect(await conflicts('overpayment')).toEqual([]);
  });

  it('Review Focus 1: two people each take 250.00 on a 250.00 invoice → paid, overpaid/credit 250.00, one conflict; replay changes nothing', async () => {
    const { a, studentId } = await teacher();
    const cashier = await staffSession(app, a.accessToken, { email: 'cashier@mail.com', role: 'cashier' });
    const batchA = [pay(studentId, '250.00')];
    const batchB = [pay(studentId, '250.00')];
    const [ra, rb] = await Promise.all([postCommands(app, a.accessToken, batchA), postCommands(app, cashier, batchB)]);
    expect([ra.body.results[0].status, rb.body.results[0].status]).toEqual(['applied', 'applied']);

    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '500.00', status: 'paid', overpaid: '250.00' });
    expect((await tdb.owner.query('select balance from student_credits')).rows).toEqual([{ balance: '250.00' }]);
    expect(await conflicts('overpayment')).toEqual([{ amount: '250.00', payment_event_id: null, status: 'open' }]);

    const seq = await lastSeq(a.tenantId);
    const audits = await count('select 1 from audit_log');
    for (const [who, batch] of [
      [a.accessToken, batchA],
      [cashier, batchB],
    ] as const) {
      const again = await postCommands(app, who, batch);
      expect(again.body.results[0]).toMatchObject({ status: 'applied', replayed: true });
    }
    expect(await count('select 1 from payment_events')).toBe(2);
    expect(await lastSeq(a.tenantId)).toBe(seq);
    expect(await count('select 1 from audit_log')).toBe(audits);
  });

  /** Review Focus 2 timeline: day1 = two days ago (UTC), net 300.00. */
  const day1 = new Date(Date.now() - 2 * 86_400_000).toISOString().slice(0, 10);
  const at = (hhmm: string) => `${day1}T${hhmm}:00.000Z`;
  const focus2 = (studentId: string) => {
    const P0 = pay(studentId, '100.00', { clientTs: at('09:00') });
    return {
      P0,
      P1: pay(studentId, '200.00', { clientTs: at('12:00') }),
      R: reopen(studentId, '100.00', { clientTs: at('10:00'), seen: [P0] }),
      P2: pay(studentId, '50.00', { clientTs: at('09:30') }),
    };
  };

  it('Review Focus 2: P0, P1, late reopen R, then P2 older than R → collected 200.00 partial; one derived voided_payment 50.00', async () => {
    const { a, studentId } = await teacher('a@mail.com', '300.00');
    const c = focus2(studentId);
    expect(await one(a.accessToken, c.P0)).toMatchObject({ status: 'applied', data: { status: 'partial', collected: '100.00' } });
    expect(await one(a.accessToken, c.P1)).toMatchObject({ status: 'applied', data: { status: 'paid', collected: '300.00' } });
    expect(await one(a.accessToken, c.R)).toMatchObject({ status: 'applied', data: { status: 'partial', collected: '200.00' } });
    // R saw exactly what it voided so far (P0 = 100.00): no conflict yet.
    expect(await conflicts('voided_payment')).toEqual([]);
    expect(await one(a.accessToken, c.P2)).toMatchObject({ status: 'applied', data: { status: 'partial', collected: '200.00', remaining: '100.00' } });

    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '200.00', status: 'partial', last_reopen_ts: new Date(at('10:00')) });
    expect(await count('select 1 from payment_events')).toBe(4);
    // R13: derived per event from the event set: R voids P0 and P2 but saw only P0.
    expect(await conflicts('voided_payment')).toEqual([{ amount: '50.00', payment_event_id: null, status: 'open' }]);
    expect((await tdb.owner.query("select event_ids from money_conflicts where kind = 'voided_payment'")).rows).toEqual([{ event_ids: [c.P2.commandId] }]);
    const reopenRow = await tdb.owner.query("select seen_collected, seen_event_ids from payment_events where kind = 'reopen'");
    expect(reopenRow.rows).toEqual([{ seen_collected: '100.00', seen_event_ids: [c.P0.commandId] }]);
    const audit = await tdb.owner.query("select data from audit_log where action = 'payment.reopened'");
    expect(audit.rows).toEqual([
      {
        data: expect.objectContaining({
          seenCollected: '100.00',
          seenSum: '100.00',
          seenEventIds: [c.P0.commandId],
          unknownSeenEventIds: [],
          voided: '100.00',
          before: expect.objectContaining({ collected: '300.00', status: 'paid' }),
          after: expect.objectContaining({ collected: '200.00', status: 'partial' }),
        }),
      },
    ]);
  });

  it('Review Focus 2: every arrival order of {P0, P1, R, P2} gives the same invoice state and the same open conflicts', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const perms = (xs: string[]): string[][] => (xs.length <= 1 ? [xs] : xs.flatMap((x, i) => perms([...xs.slice(0, i), ...xs.slice(i + 1)]).map((p) => [x, ...p])));
    const orders = perms(['P0', 'P1', 'R', 'P2']);
    expect(orders).toHaveLength(24);
    const states = new Set<string>();
    for (const order of orders) {
      const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '300.00' });
      // No invoice beforehand: whichever command arrives first creates it (R8 for a reopen).
      const c = focus2(studentId) as Record<string, CommandInput>;
      for (const k of order) expect(await one(a.accessToken, c[k])).toMatchObject({ status: 'applied' });
      const inv = (await invoiceOf(tdb, a.tenantId, studentId, month))!;
      const open = await tdb.owner.query(
        "select kind, amount from money_conflicts where student_id = $1 and status = 'open' order by kind, amount",
        [studentId],
      );
      states.add(
        JSON.stringify({ collected: inv.collected, overpaid: inv.overpaid, status: inv.status, lastReopen: inv.last_reopen_ts?.toISOString(), open: open.rows }),
      );
    }
    expect([...states]).toEqual([
      JSON.stringify({ collected: '200.00', overpaid: '0.00', status: 'partial', lastReopen: at('10:00'), open: [{ kind: 'voided_payment', amount: '50.00' }] }),
    ]);
  });

  it('a reopen that voids payments the device never saw raises voided_payment for the difference', async () => {
    const { a, studentId } = await teacher();
    await one(a.accessToken, pay(studentId, '100.00', { clientTs: new Date(Date.now() - 60_000).toISOString() }));
    const r = await one(a.accessToken, reopen(studentId, '0.00'));
    expect(r).toMatchObject({ status: 'applied', entityId: invoiceId(studentId, month), data: { status: 'pending', collected: '0.00', remaining: '250.00' } });
    expect(await conflicts('voided_payment')).toEqual([{ amount: '100.00', payment_event_id: null, status: 'open' }]);
    const ev = await tdb.owner.query("select amount, method, month, seen_collected from payment_events where kind = 'reopen'");
    expect(ev.rows).toEqual([{ amount: null, method: null, month, seen_collected: '0.00' }]);
  });

  it('R8: a reopen for a month with no invoice creates it (origin payment) and is applied, not lost', async () => {
    const { a, studentId } = await teacher();
    const prev = currentCairoMonth(-1);
    expect(await invoiceOf(tdb, a.tenantId, studentId, prev)).toBeUndefined();
    const r = await one(a.accessToken, reopen(studentId, '0.00', { month: prev }));
    expect(r).toMatchObject({ status: 'applied', entityId: invoiceId(studentId, prev), data: { status: 'pending', collected: '0.00', remaining: '250.00' } });
    expect(await invoiceOf(tdb, a.tenantId, studentId, prev)).toMatchObject({ origin: 'payment', net: '250.00', status: 'pending' });
    expect(await count("select 1 from payment_events where kind = 'reopen' and month = $1", [prev])).toBe(1);
    expect(await conflicts('voided_payment')).toEqual([]);
  });

  it('the same commandId with a different payload is command_id_reused and records nothing', async () => {
    const { a, studentId } = await teacher();
    const first = pay(studentId, '100.00');
    expect(await one(a.accessToken, first)).toMatchObject({ status: 'applied' });
    const reused = await one(a.accessToken, pay(studentId, '120.00', { commandId: first.commandId }));
    expect(reused).toMatchObject({ commandId: first.commandId, status: 'rejected', code: 'command_id_reused' });
    expect((await tdb.owner.query('select amount from payment_events')).rows).toEqual([{ amount: '100.00' }]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '100.00' });
  });

  it('clamps a future client clock: effective_ts ≤ received_at + 5 min; client_ts is kept as sent', async () => {
    const { a, studentId } = await teacher();
    const future = new Date(Date.now() + 86_400_000).toISOString();
    await one(a.accessToken, pay(studentId, '10.00', { clientTs: future }));
    const { rows } = await tdb.owner.query(
      "select client_ts, effective_ts <= received_at + interval '5 minutes' as clamped, effective_ts < client_ts as earlier from payment_events",
    );
    expect(rows).toEqual([{ client_ts: new Date(future), clamped: true, earlier: true }]);
  });

  it('rejections: zero amount and out-of-range month → validation_failed; foreign or unknown student → identical not_found; permissions', async () => {
    const { a, studentId } = await teacher();
    expect(await one(a.accessToken, pay(studentId, '0'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    // M5: one command carries at most 1,000,000.00.
    expect(await one(a.accessToken, pay(studentId, '1000000.01'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, pay(studentId, '9999999999.99'))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, pay(studentId, '10.00', { month: addMonths(month, 3) }))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, pay(studentId, '10.00', { month: '2019-12' }))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, pay(studentId, '10.00', { month: addMonths(month, 2) }))).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, pay(studentId, '10.00', { month: '2020-01' }))).toMatchObject({ status: 'applied' });

    const b = await teacher('b@mail.com');
    const strip = (r: Record<string, unknown>) => ({ ...r, commandId: undefined });
    const foreign = await one(a.accessToken, pay(b.studentId, '10.00'));
    const random = await one(a.accessToken, pay(randomUUID(), '10.00'));
    expect(foreign).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect(JSON.stringify(strip(foreign))).toBe(JSON.stringify(strip(random)));
    const foreignReopen = await one(a.accessToken, reopen(b.studentId, '0.00'));
    const randomReopen = await one(a.accessToken, reopen(randomUUID(), '0.00'));
    expect(foreignReopen).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect(JSON.stringify(strip(foreignReopen))).toBe(JSON.stringify(strip(randomReopen)));
    expect(await count('select 1 from payment_events where tenant_id = $1', [b.a.tenantId])).toBe(0);

    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
    expect(await one(assistant, pay(studentId, '10.00'))).toMatchObject({ status: 'rejected', code: 'forbidden' });
    const collector = await staffSession(app, a.accessToken, { email: 'co@mail.com', role: 'cashier', permissions: ['view_invoices', 'collect_payments'] });
    expect(await one(collector, pay(studentId, '10.00'))).toMatchObject({ status: 'applied' });
    expect(await one(collector, reopen(studentId, '0.00'))).toMatchObject({ status: 'rejected', code: 'forbidden' });
  });

  it('never refuses money: a suspended tenant and a soft-deleted student still record payments', async () => {
    const { a, studentId } = await teacher();
    await tdb.owner.query("update tenants set status = 'suspended' where id = $1", [a.tenantId]);
    expect(await one(a.accessToken, pay(studentId, '100.00'))).toMatchObject({ status: 'applied' });

    expect(await one(a.accessToken, cmd('entity.delete', { entity: 'student', id: studentId }))).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, pay(studentId, '150.00'))).toMatchObject({ status: 'applied', data: { status: 'paid' } });
    expect(await one(a.accessToken, reopen(studentId, '250.00'))).toMatchObject({ status: 'applied' });
  });
});
