import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { addMonths } from '../../src/common/dates';
import { loadEnv } from '../../src/config/env';
import { invoiceId } from '../../src/money/money-ids';
import { InvoiceLedger } from '../../src/money/invoice-ledger.service';
import { Repricer } from '../../src/money/repricer';
import { CommandRejection } from '../../src/sync/commands/command.types';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher } from '../support/sync';

type Slot = { groupId: string; date: string };

describe('per-session invoices follow attendance', () => {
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
  afterEach(() => jest.restoreAllMocks());

  const M = currentCairoMonth();
  const one = async (token: string, c: CommandInput) => (await postCommands(app, token, [c])).body.results[0];
  const applied = async (token: string, c: CommandInput) => {
    const r = await one(token, c);
    if (r.status !== 'applied') throw new Error(`${c.type} not applied: ${JSON.stringify(r)}`);
    return r;
  };
  const audits = async (action: string) => (await tdb.owner.query('select actor_type, actor_id, entity_id, data from audit_log where action = $1 order by at, id', [action])).rows;
  const sessionCount = async (studentId: string, month = M) =>
    (await tdb.owner.query('select session_count, origin, mode, cancel_reason from invoices where id = $1', [invoiceId(studentId, month)])).rows[0];
  const proposals = async (studentId: string, month = M) =>
    (
      await tdb.owner.query('select id, delta, proposed_gross, reason, status from invoice_adjustments where invoice_id = $1 order by created_at, id', [
        invoiceId(studentId, month),
      ])
    ).rows;
  const remaining = async (studentId: string, month = M) =>
    (await tdb.owner.query('select greatest(net - collected, 0)::text as r from invoices where id = $1', [invoiceId(studentId, month)])).rows[0]?.r;
  const open = async (studentId: string) => (await proposals(studentId)).filter((p) => p.status === 'proposed');
  const conflicts = async (kind: string) => (await tdb.owner.query('select amount, status, resolution from money_conflicts where kind = $1 order by created_at', [kind])).rows;

  /** Days of the current month a mark may name (date <= tenant tomorrow). */
  function currentDays(): string[] {
    const today = Number(new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', day: '2-digit' }).format(new Date()));
    const [y, m] = M.split('-').map(Number);
    const last = new Date(Date.UTC(y, m, 0)).getUTCDate();
    return Array.from({ length: Math.min(last, today + 1) }, (_, i) => `${M}-${String(i + 1).padStart(2, '0')}`);
  }

  /**
   * `n` distinct (group, date) attendance keys in the current month. Early in a month there may
   * be fewer valid dates than `n`: extra per-session groups of the same price fill the gap (the
   * student's sessions count across all groups).
   */
  async function slots(token: string, groupId: string, n: number, price = '75.00'): Promise<Slot[]> {
    const days = currentDays();
    const groups = [groupId];
    while (groups.length * days.length < n) {
      const g = randomUUID();
      await applied(token, cmd('group.create', { id: g, name: `X ${g.slice(0, 6)}`, subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', billingMode: 'per_session', pricePerSession: price }));
      groups.push(g);
    }
    return Array.from({ length: n }, (_, i) => ({ groupId: groups[Math.floor(i / days.length)], date: days[i % days.length] }));
  }

  async function teacher(mode: 'monthly' | 'per_session' = 'per_session', price = '75.00') {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = await seedBillableStudent(app, a.accessToken, { price, mode });
    return { a, token: a.accessToken, ...s };
  }
  const mark = (token: string, studentId: string, s: Slot, status = 'present') => applied(token, cmd('attendance.mark', { studentId, groupId: s.groupId, date: s.date, status }));
  const clear = (token: string, studentId: string, s: Slot) => applied(token, cmd('attendance.clear', { studentId, groupId: s.groupId, date: s.date }));
  const pay = (token: string, studentId: string, amount: string, month = M) => applied(token, cmd('payment.record', { studentId, month, amount }));

  it('marks create and follow the invoice; a paid invoice keeps following the count; a price change proposes', async () => {
    const { a, token, studentId, groupId } = await teacher();
    const s = await slots(token, groupId, 5);
    for (const x of s.slice(0, 3)) await mark(token, studentId, x);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ origin: 'attendance', gross: '225.00', net: '225.00', status: 'pending' });
    expect(await sessionCount(studentId)).toMatchObject({ session_count: 3, mode: 'per_session' });
    const created = await audits('invoice.created');
    expect(created).toEqual([expect.objectContaining({ actor_type: 'staff', actor_id: a.userId, entity_id: invoiceId(studentId, M) })]);
    expect(created[0].data).toMatchObject({ origin: 'attendance', after: { net: '75.00' } });

    await mark(token, studentId, s[0], 'late');
    expect(await sessionCount(studentId)).toMatchObject({ session_count: 3 });
    await mark(token, studentId, s[0], 'absent');
    expect(await sessionCount(studentId)).toMatchObject({ session_count: 2 });
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00', status: 'pending' });

    await pay(token, studentId, '150.00');
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ collected: '150.00', status: 'paid' });

    const r = await mark(token, studentId, s[3]);
    expect(r).toMatchObject({ status: 'applied' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '225.00', collected: '150.00', status: 'partial' });
    expect(await remaining(studentId)).toBe('75.00');
    expect(await sessionCount(studentId)).toMatchObject({ session_count: 3 });
    expect(await proposals(studentId)).toEqual([]);
    // Carried fix (a): the kept-amount rewrite of a paid invoice is audited.
    const repriced = (await audits('invoice.repriced')).map((x) => x.data);
    expect(repriced.at(-1)).toMatchObject({ before: { net: '150.00', status: 'paid' }, after: { net: '225.00', status: 'partial' }, sessionCount: 3 });

    await applied(token, cmd('group.patch', { id: groupId, fields: { pricePerSession: '80.00' } }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '225.00', status: 'partial' });
    expect(await proposals(studentId)).toEqual([expect.objectContaining({ delta: '15.00', proposed_gross: '240.00', reason: 'group_changed', status: 'proposed' })]);

    // An open proposal follows the count (never left stale); a mark never creates one by itself.
    await mark(token, studentId, s[4]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '300.00', status: 'partial' });
    expect((await proposals(studentId)).map((p) => [p.delta, p.proposed_gross, p.reason, p.status])).toEqual([
      ['15.00', '240.00', 'group_changed', 'superseded'],
      ['20.00', '320.00', 'group_changed', 'proposed'],
    ]);
  });

  it('carried fix (b): confirm prices a per-session proposal at the current count (gross == unit x session_count)', async () => {
    const { a, token, studentId, groupId } = await teacher();
    const s = await slots(token, groupId, 3);
    for (const x of s.slice(0, 2)) await mark(token, studentId, x);
    await pay(token, studentId, '150.00');
    await applied(token, cmd('group.patch', { id: groupId, fields: { pricePerSession: '80.00' } }));
    const [p] = (await proposals(studentId)).filter((x) => x.status === 'proposed');
    expect(p).toMatchObject({ delta: '10.00', proposed_gross: '160.00' });

    // A session the hooks never saw (e.g. a later import): the count moved under the proposal.
    await tdb.owner.query("insert into attendance (id, tenant_id, student_id, group_id, date, status, marked_by) values ($1, $2, $3, $4, $5, 'present', $6)", [
      randomUUID(),
      a.tenantId,
      studentId,
      s[2].groupId,
      s[2].date,
      a.userId,
    ]);
    const ok = await one(token, cmd('invoice_adjustment.confirm', { id: p.id }));
    expect(ok).toMatchObject({ status: 'applied', data: { remaining: '90.00', status: 'partial' } });
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ gross: '240.00', net: '240.00', collected: '150.00' });
    expect(await sessionCount(studentId)).toMatchObject({ session_count: 3 });
    const [confirmed] = (await audits('adjustment.confirmed')).map((x) => x.data);
    expect(confirmed).toMatchObject({ proposedGross: '160.00', appliedGross: '240.00', sessionCount: 3, after: { net: '240.00' } });
  });

  it('clearing every mark of an unpaid month cancels it as no_sessions; a new mark restores it', async () => {
    const { a, token, studentId, groupId } = await teacher();
    const s = await slots(token, groupId, 2);
    for (const x of s) await mark(token, studentId, x);
    for (const x of s) await clear(token, studentId, x);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ status: 'cancelled' });
    expect(await sessionCount(studentId)).toMatchObject({ cancel_reason: 'no_sessions' });
    expect((await audits('invoice.cancelled')).map((x) => x.data)).toEqual([expect.objectContaining({ cancelReason: 'no_sessions' })]);

    await mark(token, studentId, s[1]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ status: 'pending', net: '75.00' });
    expect(await sessionCount(studentId)).toMatchObject({ cancel_reason: null, session_count: 1 });
    expect((await audits('invoice.uncancelled')).map((x) => x.data)).toEqual([expect.objectContaining({ cancelReason: 'no_sessions' })]);
  });

  it('clearing the only mark when no invoice exists creates nothing', async () => {
    const { a, token, studentId, groupId } = await teacher();
    const [x] = await slots(token, groupId, 1);
    await mark(token, studentId, x, 'absent');
    await clear(token, studentId, x);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toBeUndefined();
  });

  it('a prepayment before any session is credit that the sessions eat, never something to review', async () => {
    const { a, token, studentId, groupId } = await teacher();
    await pay(token, studentId, '300.00');
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '0.00', overpaid: '300.00', status: 'paid' });

    for (const x of await slots(token, groupId, 4)) await mark(token, studentId, x);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '300.00', collected: '300.00', overpaid: '0.00', status: 'paid' });
    expect(await conflicts('overpayment')).toEqual([]);
    expect((await tdb.owner.query('select balance from student_credits where student_id = $1', [studentId])).rows).toEqual([{ balance: '0.00' }]);
  });

  it('a group that charges for absence: a missed class is billed too, a paid month asks before it changes, and none of it is for others', async () => {
    const { a, token, studentId, groupId } = await teacher();
    const s = await slots(token, groupId, 4);
    await mark(token, studentId, s[0]);
    await mark(token, studentId, s[1], 'absent');
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '75.00' });

    // Nothing paid yet: the month is worked out again, with the class he missed.
    await applied(token, cmd('group.patch', { id: groupId, fields: { chargeAbsence: true, sessionsPerPayment: 8 } }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00', status: 'pending' });
    expect(await sessionCount(studentId)).toMatchObject({ session_count: 2 });
    await mark(token, studentId, s[2], 'absent');
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '225.00' });
    await clear(token, studentId, s[2]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00' });

    // Paid at that: turning it off is a proposal, and the paid month still counts by what it was billed at.
    await pay(token, studentId, '150.00');
    await applied(token, cmd('group.patch', { id: groupId, fields: { chargeAbsence: false } }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00', status: 'paid' });
    expect(await open(studentId)).toEqual([expect.objectContaining({ delta: '-75.00', proposed_gross: '75.00', reason: 'group_changed' })]);
    await mark(token, studentId, s[3], 'absent');
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '225.00' });
    const [p] = await open(studentId);
    expect(p).toMatchObject({ proposed_gross: '75.00' });
    await applied(token, cmd('invoice_adjustment.confirm', { id: p.id }));
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '75.00', overpaid: '75.00', status: 'paid' });
    expect(await sessionCount(studentId)).toMatchObject({ session_count: 1 });
    // How many are paid at once bills nothing and is nobody's decision to look back at.
    const log = await audits('group.terms_changed');
    expect(log.map((x) => x.data.after.chargeAbsence)).toEqual([true, false]);
    await applied(token, cmd('group.patch', { id: groupId, fields: { sessionsPerPayment: 4 } }));
    expect(await audits('group.terms_changed')).toHaveLength(2);
    for (const bad of [{ sessionsPerPayment: 0 }, { sessionsPerPayment: 61 }, { sessionsPerPayment: 1.5 }, { chargeAbsence: 'yes' }]) {
      expect(await one(token, cmd('group.patch', { id: groupId, fields: bad }))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    }
  });

  it("a monthly-group student's attendance never creates or touches an invoice", async () => {
    const { a, token, studentId, groupId } = await teacher('monthly', '250.00');
    const [x, y] = await slots(token, groupId, 2);
    await mark(token, studentId, x);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toBeUndefined();

    await applied(token, cmd('invoice.create', { studentId, month: M }));
    const row = (await tdb.owner.query('select updated_at, gross, session_count, pricing from invoices where id = $1', [invoiceId(studentId, M)])).rows[0];
    const auditCount = Number((await tdb.owner.query('select count(*) from audit_log')).rows[0].count);
    await mark(token, studentId, y);
    await clear(token, studentId, x);
    expect((await tdb.owner.query('select updated_at, gross, session_count, pricing from invoices where id = $1', [invoiceId(studentId, M)])).rows[0]).toEqual(row);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '250.00', status: 'pending' });
    // Only the attendance writes themselves were audited, nothing money-related.
    const after = (await tdb.owner.query('select action from audit_log order by at, id offset $1', [auditCount])).rows.map((r) => r.action);
    expect(after.filter((x) => x.startsWith('invoice') || x.startsWith('adjustment'))).toEqual([]);
  });

  it('a past month follows its own snapshot price, not the current rules', async () => {
    const { a, token, studentId, groupId } = await teacher();
    const P = addMonths(M, -1);
    await mark(token, studentId, { groupId, date: `${P}-10` });
    expect(await invoiceOf(tdb, a.tenantId, studentId, P)).toMatchObject({ origin: 'attendance', net: '75.00' });
    await applied(token, cmd('group.patch', { id: groupId, fields: { pricePerSession: '80.00' } }));
    await mark(token, studentId, { groupId, date: `${P}-11` });
    expect(await invoiceOf(tdb, a.tenantId, studentId, P)).toMatchObject({ net: '150.00', status: 'pending' });
    expect(await sessionCount(studentId, P)).toMatchObject({ session_count: 2 });
  });

  it('R10: a money failure never rejects the attendance mark; a non-money failure still retries', async () => {
    const { a, token, studentId, groupId } = await teacher();
    const [x, y] = await slots(token, groupId, 2);
    const repricer = app.get(Repricer);
    jest.spyOn(repricer, 'refreshSessions').mockRejectedValueOnce(new CommandRejection('net_would_be_negative', 'boom'));
    expect(await one(token, cmd('attendance.mark', { studentId, groupId: x.groupId, date: x.date, status: 'present' }))).toMatchObject({ status: 'applied' });
    expect((await tdb.owner.query('select status from attendance where student_id = $1', [studentId])).rows).toEqual([{ status: 'present' }]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toBeUndefined();

    jest.spyOn(repricer, 'refreshSessions').mockRejectedValueOnce(new Error('connection lost'));
    expect(await one(token, cmd('attendance.mark', { studentId, groupId: y.groupId, date: y.date, status: 'present' }))).toMatchObject({ status: 'retry' });

    // The next mark catches the invoice up with every session.
    await mark(token, studentId, y);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00' });
  });

  describe('R11: per-session proposals are keyed on pricing, not on the amount delta', () => {
    const price80 = (token: string, groupId: string, pricePerSession = '80.00') => applied(token, cmd('group.patch', { id: groupId, fields: { pricePerSession } }));

    it('path 1: a price change on a 0-session prepaid invoice is proposed and followed by later marks', async () => {
      const { a, token, studentId, groupId } = await teacher();
      await pay(token, studentId, '300.00');
      await price80(token, groupId);
      expect(await open(studentId)).toEqual([expect.objectContaining({ delta: '0.00', proposed_gross: '0.00', reason: 'group_changed' })]);

      for (const x of await slots(token, groupId, 4)) await mark(token, studentId, x);
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '300.00', status: 'paid' });
      const [p] = await open(studentId);
      expect(p).toMatchObject({ delta: '20.00', proposed_gross: '320.00', reason: 'group_changed' });
      await applied(token, cmd('invoice_adjustment.confirm', { id: p.id }));
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '320.00', collected: '300.00', status: 'partial' });
      expect(await remaining(studentId)).toBe('20.00');
    });

    it('path 2: clearing every mark of a paid invoice keeps its open price proposal; re-marking prices it at 80', async () => {
      const { a, token, studentId, groupId } = await teacher();
      const s = await slots(token, groupId, 4);
      for (const x of s.slice(0, 2)) await mark(token, studentId, x);
      await pay(token, studentId, '150.00');
      await price80(token, groupId);
      expect(await open(studentId)).toEqual([expect.objectContaining({ delta: '10.00', proposed_gross: '160.00' })]);

      for (const x of s.slice(0, 2)) await clear(token, studentId, x);
      expect(await open(studentId)).toEqual([expect.objectContaining({ delta: '0.00', proposed_gross: '0.00', reason: 'group_changed' })]);
      for (const x of s) await mark(token, studentId, x);
      const [p] = await open(studentId);
      expect(p).toMatchObject({ delta: '20.00', proposed_gross: '320.00', reason: 'group_changed' });
      await applied(token, cmd('invoice_adjustment.confirm', { id: p.id }));
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '320.00', collected: '150.00', status: 'partial' });
    });

    it('discount fields that do not apply to the effective discount never raise a proposal', async () => {
      const { a, token, studentId, groupId } = await teacher();
      const s = await slots(token, groupId, 2);
      await mark(token, studentId, s[0]);
      await pay(token, studentId, '75.00');
      await applied(token, cmd('profile.patch', { fields: { siblingDiscountPercent: 20 } }));
      await applied(token, cmd('student.patch', { id: studentId, fields: { discountValue: '10.00', discountIsPercent: false } }));
      await mark(token, studentId, s[1]);
      expect(await proposals(studentId)).toEqual([]);
      expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toMatchObject({ net: '150.00', status: 'partial' });
    });

    it('a sibling-discount student at 0 sessions still gets a proposal when the sibling percent changes', async () => {
      const { token, studentId } = await teacher();
      await applied(token, cmd('profile.patch', { fields: { siblingDiscountPercent: 10 } }));
      await applied(token, cmd('student.patch', { id: studentId, fields: { discountType: 'sibling' } }));
      await pay(token, studentId, '100.00');
      expect(await proposals(studentId)).toEqual([]);
      await applied(token, cmd('profile.patch', { fields: { siblingDiscountPercent: 20 } }));
      expect(await open(studentId)).toEqual([expect.objectContaining({ delta: '0.00', proposed_gross: '0.00', reason: 'rules_changed' })]);
    });

    it('a dismissed price is not re-proposed by later marks; a new price is', async () => {
      const { token, studentId, groupId } = await teacher();
      const s = await slots(token, groupId, 3);
      await mark(token, studentId, s[0]);
      await pay(token, studentId, '75.00');
      await price80(token, groupId);
      const [p] = await open(studentId);
      await applied(token, cmd('invoice_adjustment.dismiss', { id: p.id }));
      await mark(token, studentId, s[1]);
      await mark(token, studentId, s[2]);
      expect(await open(studentId)).toEqual([]);
      await price80(token, groupId, '85.00');
      expect(await open(studentId)).toEqual([expect.objectContaining({ delta: '30.00', proposed_gross: '255.00' })]);
    });
  });

  it('R11: a money failure after a partial write is rolled back, audited invoice.refresh_skipped, and the mark applies', async () => {
    const { a, token, studentId, groupId } = await teacher();
    const [x] = await slots(token, groupId, 1);
    const ledger = app.get(InvoiceLedger);
    const real = ledger.ensureInvoice.bind(ledger);
    jest.spyOn(ledger, 'ensureInvoice').mockImplementationOnce(async (...args: Parameters<InvoiceLedger['ensureInvoice']>) => {
      const r = await real(...args);
      expect(r).toMatchObject({ created: true }); // the insert happened inside the hook
      throw new CommandRejection('net_would_be_negative', 'injected');
    });
    const r = await mark(token, studentId, x);
    expect(r).toMatchObject({ status: 'applied' });
    expect((await tdb.owner.query('select status from attendance where student_id = $1', [studentId])).rows).toEqual([{ status: 'present' }]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, M)).toBeUndefined();
    expect((await tdb.owner.query("select count(*)::int as n from sync_changes where entity = 'invoices'")).rows[0].n).toBe(0);
    expect(await audits('invoice.created')).toEqual([]);
    expect(await audits('invoice.refresh_skipped')).toEqual([
      expect.objectContaining({ actor_type: 'staff', actor_id: a.userId, data: { studentId, month: M, trigger: 'attendance.mark', code: 'net_would_be_negative' } }),
    ]);
  });

  it('R11: attendance outside the money window (before 2020-01) creates no invoice and no error', async () => {
    const { a, token, studentId, groupId } = await teacher();
    await mark(token, studentId, { groupId, date: '2019-12-15' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, '2019-12')).toBeUndefined();
    expect(await audits('invoice.refresh_skipped')).toEqual([]);
  });
});
