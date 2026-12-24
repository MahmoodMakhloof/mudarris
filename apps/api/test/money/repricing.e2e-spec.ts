import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { calendarRowId, invoiceId } from '../../src/money/money-ids';
import { Repricer } from '../../src/money/repricer';
import { CommandRejection } from '../../src/sync/commands/command.types';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher, staffSession } from '../support/sync';

interface AdjustmentRow {
  id: string;
  invoice_id: string;
  kind: string;
  delta: string;
  proposed_gross: string | null;
  proposed_discount: string | null;
  reason: string;
  note: string | null;
  status: string;
}

describe('repricing, adjustment proposals, billing calendar', () => {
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

  const M = currentCairoMonth();
  const one = async (token: string, c: CommandInput) => (await postCommands(app, token, [c])).body.results[0];
  const applied = async (token: string, c: CommandInput) => {
    const r = await one(token, c);
    if (r.status !== 'applied') throw new Error(`${c.type} not applied: ${JSON.stringify(r)}`);
    return r;
  };
  const adjustments = async (studentId: string, month = M) =>
    (
      await tdb.owner.query<AdjustmentRow>(
        'select id, invoice_id, kind, delta, proposed_gross, proposed_discount, reason, note, status from invoice_adjustments where invoice_id = $1 order by created_at, id',
        [invoiceId(studentId, month)],
      )
    ).rows;
  const proposed = async (studentId: string) => (await adjustments(studentId)).filter((a) => a.status === 'proposed');
  const lastSeq = async (tenantId: string) => Number((await tdb.owner.query('select last_seq from tenant_sync_state where tenant_id = $1', [tenantId])).rows[0]?.last_seq ?? 0);
  const audits = async (action: string) => (await tdb.owner.query('select data from audit_log where action = $1 order by at, id', [action])).rows.map((r) => r.data);

  /** Another student in `groupId` who joined a year ago. */
  async function addToGroup(token: string, groupId: string): Promise<string> {
    const id = randomUUID();
    await applied(token, cmd('student.create', { id, cardCode: `QRST${String(Math.floor(1000 + Math.random() * 9000))}`, name: 'Other', groupId, joinDate: `${currentCairoMonth(-12)}-01` }));
    return id;
  }

  async function teacher(price = '250.00') {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = await seedBillableStudent(app, a.accessToken, { price });
    return { a, token: a.accessToken, ...s };
  }
  const invoice = (token: string, studentId: string, month = M) => applied(token, cmd('invoice.create', { studentId, month }));
  const pay = (token: string, studentId: string, amount: string) => applied(token, cmd('payment.record', { studentId, month: M, amount }));
  const groupPrice = (token: string, groupId: string, pricePerMonth: string) => applied(token, cmd('group.patch', { id: groupId, fields: { pricePerMonth } }));

  it('Review Focus 3: fee change after a partial payment proposes; the unpaid peer is repriced in place', async () => {
    const { a, token, studentId: s1, groupId } = await teacher('200.00');
    const s2 = await addToGroup(token, groupId);
    await invoice(token, s1);
    await invoice(token, s2);
    await pay(token, s1, '100.00');

    await groupPrice(token, groupId, '300.00');
    expect(await invoiceOf(tdb, a.tenantId, s1, M)).toMatchObject({ net: '200.00', status: 'partial' });
    const first = await proposed(s1);
    expect(first).toEqual([expect.objectContaining({ kind: 'rules', delta: '100.00', proposed_gross: '300.00', reason: 'group_changed', status: 'proposed' })]);

    await groupPrice(token, groupId, '350.00');
    const all = await adjustments(s1);
    expect(all.map((x) => [x.delta, x.status])).toEqual([
      ['100.00', 'superseded'],
      ['150.00', 'proposed'],
    ]);
    expect(await invoiceOf(tdb, a.tenantId, s1, M)).toMatchObject({ net: '200.00', status: 'partial' });

    expect(await one(token, cmd('invoice_adjustment.confirm', { id: first[0].id }))).toMatchObject({ status: 'rejected', code: 'adjustment_not_open' });
    const ok = await one(token, cmd('invoice_adjustment.confirm', { id: all[1].id }));
    expect(ok).toMatchObject({ status: 'applied', entityId: all[1].id, data: { invoiceId: invoiceId(s1, M), remaining: '250.00', status: 'partial' } });
    expect(await invoiceOf(tdb, a.tenantId, s1, M)).toMatchObject({ gross: '350.00', net: '350.00', status: 'partial', collected: '100.00' });
    expect((await adjustments(s1)).map((x) => x.status)).toEqual(['superseded', 'confirmed']);
    expect(await audits('adjustment.confirmed')).toEqual([expect.objectContaining({ adjustmentId: all[1].id, before: expect.objectContaining({ net: '200.00' }), after: expect.objectContaining({ net: '350.00' }) })]);

    // The unpaid peer: in place, never a proposal.
    expect(await invoiceOf(tdb, a.tenantId, s2, M)).toMatchObject({ net: '350.00', status: 'pending' });
    expect(await adjustments(s2)).toEqual([]);
  });

  it('discount change after full payment: proposal; confirm → overpaid, credit and an overpayment conflict', async () => {
    const { a, token, studentId } = await teacher('250.00');
    await invoice(token, studentId);
    await pay(token, studentId, '250.00');
    await applied(token, cmd('student.patch', { id: studentId, fields: { discountType: 'custom', discountValue: '50.00', discountIsPercent: false } }));

    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '250.00', status: 'paid' });
    const [p] = await proposed(studentId);
    expect(p).toMatchObject({ delta: '-50.00', proposed_gross: '250.00', proposed_discount: '50.00', reason: 'student_changed' });
    expect(await audits('adjustment.proposed')).toHaveLength(1);

    await applied(token, cmd('invoice_adjustment.confirm', { id: p.id }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '200.00', overpaid: '50.00', status: 'paid' });
    expect((await tdb.owner.query('select balance from student_credits where student_id = $1', [studentId])).rows).toEqual([{ balance: '50.00' }]);
    expect((await tdb.owner.query("select amount, status from money_conflicts where kind = 'overpayment'")).rows).toEqual([{ amount: '50.00', status: 'open' }]);
  });

  it('a dismissal sticks: the identical change sent again does not re-propose', async () => {
    const { token, studentId } = await teacher('250.00');
    await invoice(token, studentId);
    await pay(token, studentId, '250.00');
    const patch = { id: studentId, fields: { discountType: 'custom', discountValue: '50.00', discountIsPercent: false } };
    await applied(token, cmd('student.patch', patch));
    const [p] = await proposed(studentId);
    const d = await one(token, cmd('invoice_adjustment.dismiss', { id: p.id }));
    expect(d).toMatchObject({ status: 'applied', entityId: p.id });
    expect(await audits('adjustment.dismissed')).toHaveLength(1);
    expect(await one(token, cmd('invoice_adjustment.dismiss', { id: p.id }))).toMatchObject({ status: 'rejected', code: 'adjustment_not_open' });
    expect(await one(token, cmd('invoice_adjustment.confirm', { id: p.id }))).toMatchObject({ status: 'rejected', code: 'adjustment_not_open' });

    await applied(token, cmd('student.patch', patch));
    expect((await adjustments(studentId)).map((x) => x.status)).toEqual(['dismissed']);
  });

  it('an unpaid invoice is repriced in place (audited); the previous month is outside the window', async () => {
    const { a, token, studentId, groupId } = await teacher('200.00');
    const prev = currentCairoMonth(-1);
    await invoice(token, studentId, prev);
    await invoice(token, studentId);
    await groupPrice(token, groupId, '350.00');

    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ gross: '350.00', net: '350.00', status: 'pending' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, prev)).toMatchObject({ net: '200.00' });
    expect(await adjustments(studentId)).toEqual([]);
    const rep = await audits('invoice.repriced');
    expect(rep).toEqual([expect.objectContaining({ reason: 'group_changed', before: expect.objectContaining({ net: '200.00' }), after: expect.objectContaining({ net: '350.00' }) })]);
  });

  it('billing calendar: 0% cancels unpaid as holiday and proposes on paid; 50% restores; 100% deletes the row', async () => {
    const { a, token, studentId: s1, groupId } = await teacher('250.00');
    const s2 = await addToGroup(token, groupId);
    await invoice(token, s1);
    await invoice(token, s2);
    await pay(token, s2, '100.00');

    const zero = await one(token, cmd('billing_calendar.set', { month: M, percent: 0 }));
    expect(zero).toMatchObject({ status: 'applied', entityId: calendarRowId(M) });
    const c1 = await tdb.owner.query('select status, cancel_reason from invoices where id = $1', [invoiceId(s1, M)]);
    expect(c1.rows).toEqual([{ status: 'cancelled', cancel_reason: 'holiday' }]);
    expect(await proposed(s2)).toEqual([expect.objectContaining({ delta: '-250.00', proposed_gross: '0.00', reason: 'calendar_changed' })]);
    expect(await invoiceOf(tdb, a.tenantId, s2, M)).toMatchObject({ net: '250.00', status: 'partial' });
    expect(await audits('billing_calendar.changed')).toEqual([expect.objectContaining({ month: M, before: { percent: 100 }, after: { percent: 0 } })]);

    await applied(token, cmd('billing_calendar.set', { month: M, percent: 50 }));
    expect(await invoiceOf(tdb, a.tenantId, s1, M)).toMatchObject({ status: 'pending', net: '125.00' });
    expect((await tdb.owner.query('select cancel_reason from invoices where id = $1', [invoiceId(s1, M)])).rows).toEqual([{ cancel_reason: null }]);
    expect(await proposed(s2)).toEqual([expect.objectContaining({ delta: '-125.00', proposed_gross: '125.00' })]);

    const before = await lastSeq(a.tenantId);
    await applied(token, cmd('billing_calendar.set', { month: M, percent: 100 }));
    const feed = await request(app.getHttpServer()).get(`/sync/changes?after=${before}`).set({ Authorization: `Bearer ${token}` });
    expect(feed.body.changes).toEqual(expect.arrayContaining([expect.objectContaining({ entity: 'billing_calendar', id: calendarRowId(M), op: 'delete', data: null })]));
    expect(await tdb.owner.query('select 1 from billing_calendar').then((r) => r.rowCount)).toBe(0);
    expect(await invoiceOf(tdb, a.tenantId, s1, M)).toMatchObject({ net: '250.00' });
    // Back at the original amount: no open proposal remains.
    expect(await proposed(s2)).toEqual([]);
  });

  it('billing_calendar.set validates percent and month; permissions', async () => {
    const { token } = await teacher();
    for (const payload of [
      { month: M, percent: 101 },
      { month: M, percent: 12.5 },
      { month: M, percent: -1 },
      { month: currentCairoMonth(3), percent: 50 },
      { month: '2019-12', percent: 50 },
    ]) {
      expect(await one(token, cmd('billing_calendar.set', payload))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    }
    const cashier = await staffSession(app, token, { email: 'c@mail.com', role: 'cashier', permissions: ['view_invoices', 'collect_payments'] });
    expect(await one(cashier, cmd('billing_calendar.set', { month: M, percent: 50 }))).toMatchObject({ code: 'forbidden' });
    expect(await one(cashier, cmd('invoice_adjustment.confirm', { id: randomUUID() }))).toMatchObject({ code: 'forbidden' });
    expect(await one(cashier, cmd('invoice_adjustment.dismiss', { id: randomUUID() }))).toMatchObject({ code: 'forbidden' });
    expect(await one(token, cmd('invoice_adjustment.confirm', { id: randomUUID() }))).toMatchObject({ code: 'not_found' });
  });

  it('profile.patch siblingDiscountPercent reprices an unpaid sibling invoice', async () => {
    const { a, token, studentId } = await teacher('250.00');
    await applied(token, cmd('student.patch', { id: studentId, fields: { discountType: 'sibling' } }));
    await invoice(token, studentId);
    await applied(token, cmd('profile.patch', { fields: { siblingDiscountPercent: 25 } }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ discount: '62.50', net: '187.50' });
    expect(await audits('invoice.repriced')).toEqual([expect.objectContaining({ reason: 'rules_changed' })]);
  });

  it('a new bill day moves the open months to it, and leaves the paid ones and the past alone', async () => {
    const { a, token, studentId: open, groupId } = await teacher();
    const paid = await addToGroup(token, groupId);
    const last = currentCairoMonth(-1);
    for (const [studentId, month] of [[open, M], [open, last], [paid, M]]) await invoice(token, studentId, month);
    await pay(token, paid, '250.00');
    const billDay = (day: number) => applied(token, cmd('profile.patch', { fields: { billDay: day } }));
    const dates = async (studentId: string, month = M) =>
      (await tdb.owner.query("select to_char(issued_on, 'YYYY-MM-DD') as issued, to_char(due_on, 'YYYY-MM-DD') as due from invoices where id = $1", [invoiceId(studentId, month)])).rows[0];
    const [now, past, settled] = [await dates(open), await dates(open, last), await dates(paid)];
    expect(now).toEqual({ issued: `${M}-25`, due: settled.due });

    await billDay(1);
    expect(await dates(open)).toEqual({ issued: `${M}-01`, due: `${M}-01` });
    expect(await dates(open, last)).toEqual(past);
    expect(await dates(paid)).toEqual(settled);
    // The amounts were never touched.
    expect(await audits('invoice.repriced')).toEqual([]);

    // The same day again writes nothing on the invoices.
    const seq = await lastSeq(a.tenantId);
    await billDay(1);
    expect(await lastSeq(a.tenantId)).toBe(seq);
    await billDay(25);
    expect(await dates(open)).toEqual(now);
  });

  it('a profile.patch without billing fields touches no invoice and adds only the profile seq', async () => {
    const { a, token, studentId } = await teacher('250.00');
    await invoice(token, studentId);
    const inv = async () => (await tdb.owner.query('select updated_at, net from invoices where id = $1', [invoiceId(studentId, M)])).rows[0];
    const before = { seq: await lastSeq(a.tenantId), inv: await inv() };
    await applied(token, cmd('profile.patch', { fields: { slogan: 'Learn well' } }));
    expect(await lastSeq(a.tenantId)).toBe(before.seq + 1);
    expect(await inv()).toEqual(before.inv);
  });

  it('invoice.adjust also records a manual, confirmed adjustment row (in the feed)', async () => {
    const { token, studentId } = await teacher('250.00');
    await invoice(token, studentId);
    const head = await lastSeq((await tdb.owner.query('select tenant_id from students where id = $1', [studentId])).rows[0].tenant_id);
    await applied(token, cmd('invoice.adjust', { studentId, month: M, delta: '-50.00', reason: 'sibling favour' }));
    const rows = await adjustments(studentId);
    expect(rows).toEqual([expect.objectContaining({ kind: 'manual', delta: '-50.00', proposed_gross: null, reason: 'manual', note: 'sibling favour', status: 'confirmed' })]);
    const feed = await request(app.getHttpServer()).get(`/sync/changes?after=${head}`).set({ Authorization: `Bearer ${token}` });
    const entry = feed.body.changes.find((c: { entity: string }) => c.entity === 'invoice_adjustments');
    expect(entry).toMatchObject({
      op: 'upsert',
      id: rows[0].id,
      data: {
        id: rows[0].id,
        invoiceId: invoiceId(studentId, M),
        studentId,
        month: M,
        kind: 'manual',
        delta: '-50.00',
        proposedGross: null,
        proposedDiscount: null,
        reason: 'manual',
        note: 'sibling favour',
        status: 'confirmed',
        createdBy: expect.any(String),
        decidedBy: expect.any(String),
        decidedAt: expect.any(String),
        createdAt: expect.any(String),
      },
    });
  });

  describe('R10: repricing never rejects the triggering edit', () => {
    it('a negative manual adjustment: group.patch applies, the invoice keeps its net, a proposal is raised; confirming it → net_would_be_negative', async () => {
      const { a, token, studentId, groupId } = await teacher('250.00');
      await invoice(token, studentId);
      await applied(token, cmd('invoice.adjust', { studentId, month: M, delta: '-100.00', reason: 'favour' }));
      expect(await one(token, cmd('group.patch', { id: groupId, fields: { pricePerMonth: '80.00' } }))).toMatchObject({ status: 'applied' });
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ gross: '250.00', net: '150.00', status: 'pending' });
      const [p] = await proposed(studentId);
      expect(p).toMatchObject({ kind: 'rules', delta: '-170.00', proposed_gross: '80.00', reason: 'group_changed' });
      expect(await one(token, cmd('invoice_adjustment.confirm', { id: p.id }))).toMatchObject({ status: 'rejected', code: 'net_would_be_negative' });
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00' });
      expect((await proposed(studentId)).map((x) => x.id)).toEqual([p.id]);
    });

    it('a 20% calendar month on such an invoice: billing_calendar.set applies, proposal instead of in place', async () => {
      const { a, token, studentId } = await teacher('250.00');
      await invoice(token, studentId);
      await applied(token, cmd('invoice.adjust', { studentId, month: M, delta: '-100.00', reason: 'favour' }));
      expect(await one(token, cmd('billing_calendar.set', { month: M, percent: 20 }))).toMatchObject({ status: 'applied', data: { proposed: 1, repriced: 0 } });
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ gross: '250.00', net: '150.00' });
      expect(await proposed(studentId)).toEqual([expect.objectContaining({ delta: '-200.00', proposed_gross: '50.00', reason: 'calendar_changed' })]);
    });

    it('a calendar change cancels as holiday only at 0%: an unbillable (no group) invoice in a 50% month stays', async () => {
      const { a, token, studentId } = await teacher('250.00');
      await invoice(token, studentId);
      await applied(token, cmd('student.patch', { id: studentId, fields: { groupId: null } }));
      await applied(token, cmd('billing_calendar.set', { month: M, percent: 50 }));
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ status: 'pending', net: '250.00' });
    });

    it('invoice.cancel supersedes the open proposal; it can no longer be confirmed', async () => {
      const { a, token, studentId, groupId } = await teacher('250.00');
      await invoice(token, studentId);
      await pay(token, studentId, '100.00');
      await groupPrice(token, groupId, '300.00');
      const [p] = await proposed(studentId);
      const seenEventIds = (await tdb.owner.query("select id from payment_events where student_id = $1 and kind = 'payment'", [studentId])).rows.map((r) => r.id);
      await applied(token, cmd('payment.reopen', { studentId, month: M, seenCollected: '100.00', seenEventIds }));
      await applied(token, cmd('invoice.cancel', { studentId, month: M }));
      expect((await adjustments(studentId)).map((x) => x.status)).toEqual(['superseded']);
      expect(await one(token, cmd('invoice_adjustment.confirm', { id: p.id }))).toMatchObject({ status: 'rejected', code: 'adjustment_not_open' });
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ status: 'cancelled', net: '250.00' });
    });
  });

  describe('M3: money hooks of 2a edits run in their own savepoint', () => {
    afterEach(() => jest.restoreAllMocks());

    /** Makes the next call of `method` do its real work, then reject (a money failure after a partial write). */
    const failAfterWrite = (method: 'repriceGroup' | 'repriceStudent' | 'repriceTenant' | 'repriceMonth', err: Error) => {
      const repricer = app.get(Repricer);
      const real = (repricer[method] as (...a: unknown[]) => Promise<unknown>).bind(repricer);
      jest.spyOn(repricer, method).mockImplementationOnce((async (...args: unknown[]) => {
        await real(...args);
        throw err;
      }) as never);
    };
    const skipped = async () =>
      (await tdb.owner.query("select entity, entity_id, data from audit_log where action = 'invoice.refresh_skipped' order by at, id")).rows;

    it('group / student / profile / calendar edits apply when repricing is rejected; the repricing is rolled back and audited', async () => {
      const { a, token, studentId, groupId } = await teacher('250.00');
      await invoice(token, studentId);

      failAfterWrite('repriceGroup', new CommandRejection('net_would_be_negative', 'injected'));
      await applied(token, cmd('group.patch', { id: groupId, fields: { pricePerMonth: '300.00' } }));
      expect((await tdb.owner.query('select price_per_month from groups where id = $1', [groupId])).rows).toEqual([{ price_per_month: '300.00' }]);
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '250.00' });

      failAfterWrite('repriceStudent', new CommandRejection('validation_failed', 'injected'));
      await applied(token, cmd('student.patch', { id: studentId, fields: { discountType: 'custom', discountValue: '50.00', discountIsPercent: false } }));
      expect((await tdb.owner.query('select discount_type from students where id = $1', [studentId])).rows).toEqual([{ discount_type: 'custom' }]);
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '250.00' });

      failAfterWrite('repriceTenant', new CommandRejection('validation_failed', 'injected'));
      await applied(token, cmd('profile.patch', { fields: { siblingDiscountPercent: 20 } }));

      failAfterWrite('repriceMonth', new CommandRejection('validation_failed', 'injected'));
      expect(await one(token, cmd('billing_calendar.set', { month: M, percent: 50 }))).toMatchObject({ status: 'applied', data: { percent: 50, refreshSkipped: true } });
      expect((await tdb.owner.query('select percent from billing_calendar')).rows).toEqual([{ percent: 50 }]);
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '250.00', status: 'pending' });
      expect(await proposed(studentId)).toEqual([]);

      expect(await skipped()).toEqual([
        { entity: 'group', entity_id: groupId, data: { groupId, trigger: 'group.patch', code: 'net_would_be_negative' } },
        { entity: 'student', entity_id: studentId, data: { studentId, trigger: 'student.patch', code: 'validation_failed' } },
        { entity: 'teacher_profile', entity_id: a.tenantId, data: { trigger: 'profile.patch', code: 'validation_failed' } },
        { entity: 'billing_calendar', entity_id: calendarRowId(M), data: { month: M, trigger: 'billing_calendar.set', code: 'validation_failed' } },
      ]);
    });

    it('a transient (non-rejection) money failure still retries the whole edit', async () => {
      const { token, studentId, groupId } = await teacher('250.00');
      await invoice(token, studentId);
      failAfterWrite('repriceGroup', new Error('connection lost (injected)'));
      expect(await one(token, cmd('group.patch', { id: groupId, fields: { pricePerMonth: '300.00' } }))).toMatchObject({ status: 'retry' });
      expect((await tdb.owner.query('select price_per_month from groups where id = $1', [groupId])).rows).toEqual([{ price_per_month: '250.00' }]);
      expect(await skipped()).toEqual([]);
    });
  });
});
