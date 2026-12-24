import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { addMonths } from '../../src/common/dates';
import { loadEnv } from '../../src/config/env';
import { InvoiceJob } from '../../src/money/invoice-job';
import { invoiceId } from '../../src/money/money-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher, staffSession } from '../support/sync';

/** V-ADVANCE: what a family pays over is spent on what comes next, by itself. */
describe('money paid in advance', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let job: InvoiceJob;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
    job = app.get(InvoiceJob);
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

  const M = currentCairoMonth();
  const LAST = addMonths(M, -1);
  const NEXT = addMonths(M, 1);
  const applied = async (token: string, c: CommandInput) => {
    const r = (await postCommands(app, token, [c])).body.results[0];
    if (r.status !== 'applied') throw new Error(`${c.type} not applied: ${JSON.stringify(r)}`);
    return r;
  };
  const pay = (token: string, studentId: string, month: string, amount: string) => applied(token, cmd('payment.record', { studentId, month, amount }));
  const invoice = (token: string, studentId: string, month: string) => applied(token, cmd('invoice.create', { studentId, month }));
  const mark = (token: string, studentId: string, groupId: string, date: string, status = 'present') =>
    applied(token, cmd('attendance.mark', { studentId, groupId, date, status }));
  const balance = async (studentId: string) => (await tdb.owner.query('select balance from student_credits where student_id = $1', [studentId])).rows[0]?.balance ?? '0.00';
  const spent = async (studentId: string) =>
    (await tdb.owner.query("select id, month, amount, actor_id from payment_events where student_id = $1 and kind = 'credit' order by month, effective_ts, id", [studentId])).rows;
  const conflicts = async () => (await tdb.owner.query('select kind from money_conflicts')).rows;
  const lastSeq = async (tenantId: string) => Number((await tdb.owner.query('select last_seq from tenant_sync_state where tenant_id = $1', [tenantId])).rows[0].last_seq);

  async function teacher(price: string, mode: 'monthly' | 'per_session' = 'monthly') {
    const a = await signupTeacher(app, `t${randomUUID().slice(0, 8)}@mail.com`);
    return { a, token: a.accessToken, ...(await seedBillableStudent(app, a.accessToken, { price, mode })) };
  }

  it('two months paid at once: nothing to review, and the next month comes out paid, in the monthly run, with no name asked', async () => {
    const { a, token, studentId } = await teacher('250.00');
    await invoice(token, studentId, LAST);
    await pay(token, studentId, LAST, '250.00');
    await pay(token, studentId, M, '500.00');
    expect(await balance(studentId)).toBe('250.00');
    expect(await conflicts()).toEqual([]);

    // The 28th of next month, whatever the bill day is.
    expect(await job.runOnce(new Date(`${NEXT}-28T12:00:00Z`))).toMatchObject({ created: 1, failed: [] });
    expect(await invoiceOf(tdb, a.tenantId, studentId, NEXT)).toMatchObject({ origin: 'job', status: 'paid', collected: '250.00', overpaid: '0.00' });
    expect(await balance(studentId)).toBe('0.00');
    const [line] = await spent(studentId);
    expect(line).toMatchObject({ month: NEXT, amount: '250.00', actor_id: a.userId });
    const log = await tdb.owner.query("select actor_type, actor_id, entity_id, data from audit_log where action = 'credit.spent'");
    expect(log.rows).toEqual([
      {
        actor_type: 'system',
        actor_id: null,
        entity_id: invoiceId(studentId, NEXT),
        data: expect.objectContaining({ studentId, month: NEXT, creditEventId: line.id, amount: '250.00', after: expect.objectContaining({ status: 'paid' }) }),
      },
    ]);

    // Another run finds nothing to do and writes nothing.
    const seq = await lastSeq(a.tenantId);
    await job.runOnce(new Date(`${NEXT}-28T13:00:00Z`));
    expect(await lastSeq(a.tenantId)).toBe(seq);
  });

  it('what is over goes to the oldest open month first, and only what is asked', async () => {
    const { a, token, studentId } = await teacher('250.00');
    const older = addMonths(M, -2);
    for (const month of [older, LAST, M]) await invoice(token, studentId, month);
    await pay(token, studentId, M, '600.00');
    expect(await invoiceOf(tdb, a.tenantId, studentId, older)).toMatchObject({ status: 'paid', collected: '250.00' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, LAST)).toMatchObject({ status: 'partial', collected: '100.00' });
    expect(await balance(studentId)).toBe('0.00');

    // An extra put on a paid month is paid from what is over too.
    await pay(token, studentId, LAST, '200.00');
    expect(await balance(studentId)).toBe('50.00');
    await applied(token, cmd('invoice.add_extra', { studentId, month: M, title: 'ملزمة', amount: '30.00' }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ status: 'paid', net: '280.00' });
    expect(await balance(studentId)).toBe('20.00');
    expect(await conflicts()).toEqual([]);
  });

  it('by the class: eight paid ahead last a month and a bit, moved once to the new month, until they are over', async () => {
    const { a, token, studentId, groupId } = await teacher('50.00', 'per_session');
    await pay(token, studentId, LAST, '400.00');
    for (let d = 1; d <= 6; d++) await mark(token, studentId, groupId, `${LAST}-0${d}`);
    expect(await invoiceOf(tdb, a.tenantId, studentId, LAST)).toMatchObject({ net: '300.00', collected: '400.00', overpaid: '100.00', status: 'paid' });
    expect(await balance(studentId)).toBe('100.00');

    // The seventh and the eighth, in the new month.
    const day = `${M}-01`;
    const evening = randomUUID();
    const third = randomUUID();
    for (const id of [evening, third]) {
      await applied(token, cmd('group.create', { id, name: `E ${id.slice(0, 5)}`, subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', billingMode: 'per_session', pricePerSession: '50.00' }));
    }
    await mark(token, studentId, groupId, day);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '50.00', collected: '100.00', status: 'paid' });
    expect(await balance(studentId)).toBe('50.00');
    await mark(token, studentId, evening, day);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '100.00', collected: '100.00', status: 'paid' });
    expect(await balance(studentId)).toBe('0.00');
    // One line for the family to read, not one for each class.
    expect(await spent(studentId)).toEqual([expect.objectContaining({ month: M, amount: '100.00', actor_id: a.userId })]);

    await mark(token, studentId, third, day);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00', collected: '100.00', status: 'partial' });
    expect(await conflicts()).toEqual([]);

    // A mark taken back gives its price back, and the next class eats it again: no new line.
    await mark(token, studentId, evening, day, 'absent');
    await mark(token, studentId, evening, day);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00', collected: '100.00' });
    expect(await spent(studentId)).toHaveLength(1);
  });

  it('credit somebody takes off a month stays off it, so the money can be handed back', async () => {
    const { a, token, studentId } = await teacher('250.00');
    await pay(token, studentId, M, '500.00');
    await invoice(token, studentId, NEXT);
    expect(await invoiceOf(tdb, a.tenantId, studentId, NEXT)).toMatchObject({ status: 'paid' });
    const [line] = await spent(studentId);
    await applied(token, cmd('payment.reopen', { studentId, month: NEXT, seenCollected: '250.00', seenEventIds: [line.id] }, { clientTs: new Date(Date.now() + 60_000).toISOString() }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, NEXT)).toMatchObject({ status: 'pending', collected: '0.00' });
    await job.runOnce(new Date(`${NEXT}-28T12:00:00Z`));
    await applied(token, cmd('invoice.adjust', { studentId, month: NEXT, delta: '10.00', reason: 'x' }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, NEXT)).toMatchObject({ status: 'pending', collected: '0.00' });
    expect(await balance(studentId)).toBe('250.00');
    expect(await applied(token, cmd('credit.refund', { studentId, amount: '250.00' }))).toMatchObject({ data: { balance: '0.00' } });
  });

  describe('the same month taken by two people', () => {
    /** The teacher and his cashier both write 250 for this month, and next month is open. */
    async function twice() {
      const t = await teacher('250.00');
      const cashier = await staffSession(app, t.token, { email: `c${randomUUID().slice(0, 8)}@mail.com`, role: 'cashier' });
      await pay(t.token, t.studentId, M, '250.00');
      await pay(cashier, t.studentId, M, '250.00');
      await invoice(t.token, t.studentId, NEXT);
      const [over] = (await tdb.owner.query("select id from money_conflicts where kind = 'overpayment' and status = 'open'")).rows;
      return { ...t, over };
    }
    const next = async (t: { a: { tenantId: string }; studentId: string }) => (await invoiceOf(tdb, t.a.tenantId, t.studentId, NEXT))!.status;
    const state = async () => (await tdb.owner.query('select status, resolution, acknowledged_amount from money_conflicts')).rows;

    it('waits until somebody says it was paid twice, then pays the next month', async () => {
      const t = await twice();
      await job.runOnce(new Date(`${NEXT}-28T12:00:00Z`));
      expect(await next(t)).toBe('pending');
      expect(await balance(t.studentId)).toBe('250.00');
      await applied(t.token, cmd('money_conflict.resolve', { id: t.over.id, action: 'acknowledge' }));
      expect(await next(t)).toBe('paid');
      expect(await balance(t.studentId)).toBe('0.00');
    });

    it('was written twice: undone and written once, there is nothing over and next month is still owed', async () => {
      const t = await twice();
      const seen = (await tdb.owner.query("select id from payment_events where kind = 'payment'")).rows.map((r) => r.id);
      const at = (s: number) => ({ clientTs: new Date(Date.now() + s * 1000).toISOString() });
      await applied(t.token, cmd('payment.reopen', { studentId: t.studentId, month: M, seenCollected: '500.00', seenEventIds: seen }, at(1)));
      await applied(t.token, cmd('payment.record', { studentId: t.studentId, month: M, amount: '250.00' }, at(2)));
      expect(await state()).toEqual([{ status: 'resolved', resolution: 'cleared', acknowledged_amount: null }]);
      expect(await next(t)).toBe('pending');
      expect(await balance(t.studentId)).toBe('0.00');
    });

    it('handed back: the question goes with the money, and less than all of it leaves both', async () => {
      const t = await twice();
      await applied(t.token, cmd('credit.refund', { studentId: t.studentId, amount: '100.00' }));
      expect(await state()).toEqual([{ status: 'open', resolution: null, acknowledged_amount: null }]);
      expect(await next(t)).toBe('pending');
      await applied(t.token, cmd('credit.refund', { studentId: t.studentId, amount: '150.00' }));
      expect(await state()).toEqual([{ status: 'resolved', resolution: 'acknowledged', acknowledged_amount: '250.00' }]);
      expect(await next(t)).toBe('pending');

      // What he had besides pays for him at once.
      const u = await twice();
      await pay(u.token, u.studentId, M, '40.00');
      await applied(u.token, cmd('credit.refund', { studentId: u.studentId, amount: '290.00' }));
      expect(await balance(u.studentId)).toBe('0.00');
      const v = await twice();
      await pay(v.token, v.studentId, LAST, '300.00');
      expect(await balance(v.studentId)).toBe('300.00');
      await applied(v.token, cmd('credit.refund', { studentId: v.studentId, amount: '250.00' }));
      expect(await invoiceOf(tdb, v.a.tenantId, v.studentId, NEXT)).toMatchObject({ status: 'partial', collected: '50.00' });
    });
  });

  it('one student\'s money never pays for another, nor for another teacher\'s', async () => {
    const x = await teacher('250.00');
    const y = await teacher('250.00');
    const other = await seedBillableStudent(app, x.token, { price: '250.00' });
    await invoice(x.token, other.studentId, M);
    await invoice(y.token, y.studentId, M);
    await pay(x.token, x.studentId, M, '700.00');
    await job.runOnce(new Date());
    expect(await invoiceOf(tdb, x.a.tenantId, other.studentId, M)).toMatchObject({ status: 'pending' });
    expect(await invoiceOf(tdb, y.a.tenantId, y.studentId, M)).toMatchObject({ status: 'pending' });
    expect(await balance(other.studentId)).toBe('0.00');
  });
});
