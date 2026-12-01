import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { loadEnv } from '../../src/config/env';
import { invoiceId } from '../../src/money/money-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('invoice.create / cancel / uncancel / adjust', () => {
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
  const key = (studentId: string) => ({ studentId, month });
  const count = async (q: string) => (await tdb.owner.query(`select count(*)::int as n from (${q}) x`)).rows[0].n as number;

  async function teacher() {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    return { a, ...s };
  }

  it('I1: invoice.create for a per-session student with 0 sessions (net 0.00) → paid, audited paid', async () => {
    const a = await signupTeacher(app, 'ps@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '50.00', mode: 'per_session' });
    expect(await one(a.accessToken, cmd('invoice.create', key(studentId)))).toMatchObject({
      status: 'applied',
      data: { status: 'paid', collected: '0.00', remaining: '0.00', overpaid: '0.00' },
    });
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ net: '0.00', status: 'paid' });
    const audit = await tdb.owner.query("select data from audit_log where action = 'invoice.created'");
    expect(audit.rows).toEqual([{ data: expect.objectContaining({ after: expect.objectContaining({ net: '0.00', status: 'paid' }) }) }]);
  });

  it('invoice.create is idempotent across command ids; an unbillable student is not_billable', async () => {
    const { a, studentId } = await teacher();
    const r1 = await one(a.accessToken, cmd('invoice.create', key(studentId)));
    const r2 = await one(a.accessToken, cmd('invoice.create', key(studentId)));
    expect(r1).toMatchObject({ status: 'applied', entityId: invoiceId(studentId, month) });
    expect(r2).toMatchObject({ status: 'applied', entityId: invoiceId(studentId, month) });
    expect(await count('select 1 from invoices')).toBe(1);
    expect((await invoiceOf(tdb, a.tenantId, studentId, month))?.origin).toBe('manual');

    const loose = randomUUID();
    const made = await one(a.accessToken, cmd('student.create', { id: loose, cardCode: 'ABCD2345', name: 'Loose', joinDate: `${currentCairoMonth(-12)}-01` }));
    expect(made.status).toBe('applied');
    expect(await one(a.accessToken, cmd('invoice.create', key(loose)))).toMatchObject({ status: 'rejected', code: 'not_billable' });
  });

  it('cancel an unpaid invoice → cancelled, remaining 0.00; with payments → invoice_has_payments; repeat is a no-op', async () => {
    const { a, studentId } = await teacher();
    await one(a.accessToken, cmd('invoice.create', key(studentId)));
    const c = await one(a.accessToken, cmd('invoice.cancel', { ...key(studentId), reason: 'holiday trip' }));
    expect(c).toMatchObject({ status: 'applied', data: { status: 'cancelled', remaining: '0.00' } });
    const inv = await invoiceOf(tdb, a.tenantId, studentId, month);
    expect(inv?.status).toBe('cancelled');
    const audits = async (action: string) => count(`select 1 from audit_log where action = '${action}'`);
    expect(await audits('invoice.cancelled')).toBe(1);
    await one(a.accessToken, cmd('invoice.cancel', key(studentId)));
    expect(await audits('invoice.cancelled')).toBe(1);

    const b = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    await one(a.accessToken, cmd('payment.record', { ...key(b.studentId), amount: '50.00' }));
    expect(await one(a.accessToken, cmd('invoice.cancel', key(b.studentId)))).toMatchObject({ status: 'rejected', code: 'invoice_has_payments' });
    expect((await invoiceOf(tdb, a.tenantId, b.studentId, month))?.status).toBe('partial');
  });

  it('payment on a cancelled invoice → overpaid + credit + conflict; uncancel clears them', async () => {
    const { a, studentId } = await teacher();
    await one(a.accessToken, cmd('invoice.create', key(studentId)));
    await one(a.accessToken, cmd('invoice.cancel', key(studentId)));
    const p = await one(a.accessToken, cmd('payment.record', { ...key(studentId), amount: '100.00' }));
    expect(p).toMatchObject({ status: 'applied', data: { overpaid: '100.00', remaining: '0.00' } });
    const credit = () => tdb.owner.query('select balance from student_credits where student_id = $1', [studentId]);
    expect((await credit()).rows[0].balance).toBe('100.00');
    const conf = await tdb.owner.query("select amount, status from money_conflicts where kind = 'overpayment'");
    expect(conf.rows).toEqual([{ amount: '100.00', status: 'open' }]);

    const u = await one(a.accessToken, cmd('invoice.uncancel', key(studentId)));
    expect(u).toMatchObject({ status: 'applied', data: { status: 'partial', collected: '100.00', remaining: '150.00', overpaid: '0.00' } });
    const inv = await invoiceOf(tdb, a.tenantId, studentId, month);
    expect(inv).toMatchObject({ status: 'partial', net: '250.00', overpaid: '0.00' });
    const after = await tdb.owner.query("select status, resolution from money_conflicts where kind = 'overpayment'");
    expect(after.rows).toEqual([{ status: 'resolved', resolution: 'cleared' }]);
    expect((await credit()).rows[0].balance).toBe('0.00');
    const un = await tdb.owner.query("select data from audit_log where action = 'invoice.uncancelled'");
    expect(un.rows).toHaveLength(1);
    expect(un.rows[0].data).toMatchObject({ cancelReason: 'manual', before: { status: 'cancelled' }, after: { status: 'partial' } });
  });

  it('invoice.adjust: -50.00 → net 200.00; -500.00 → net_would_be_negative (M4); above 1,000,000.00 → validation_failed (M5); audited', async () => {
    const { a, studentId } = await teacher();
    await one(a.accessToken, cmd('invoice.create', key(studentId)));
    const r = await one(a.accessToken, cmd('invoice.adjust', { ...key(studentId), delta: '-50.00', reason: 'sibling favour' }));
    expect(r.status).toBe('applied');
    expect((await invoiceOf(tdb, a.tenantId, studentId, month))?.net).toBe('200.00');
    const bad = await one(a.accessToken, cmd('invoice.adjust', { ...key(studentId), delta: '-500.00', reason: 'too much' }));
    expect(bad).toMatchObject({ status: 'rejected', code: 'net_would_be_negative' });
    for (const delta of ['1000000.01', '-1000000.01']) {
      expect(await one(a.accessToken, cmd('invoice.adjust', { ...key(studentId), delta, reason: 'cap' }))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    }
    expect((await invoiceOf(tdb, a.tenantId, studentId, month))?.net).toBe('200.00');
    const audit = await tdb.owner.query("select data from audit_log where action = 'invoice.adjusted'");
    expect(audit.rows).toHaveLength(1);
    expect(audit.rows[0].data).toMatchObject({ delta: '-50.00', reason: 'sibling favour', before: { net: '250.00' }, after: { net: '200.00' } });
    // missing reason / unknown invoice
    expect(await one(a.accessToken, cmd('invoice.adjust', { ...key(studentId), delta: '-1.00', reason: '' }))).toMatchObject({ code: 'validation_failed' });
    expect(await one(a.accessToken, cmd('invoice.adjust', { studentId, month: currentCairoMonth(1), delta: '5.00', reason: 'x' }))).toMatchObject({ code: 'not_found' });
  });

  it('a cashier without edit_invoices is forbidden', async () => {
    const { a, studentId } = await teacher();
    const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier', permissions: ['view_invoices', 'collect_payments'] });
    for (const c of [
      cmd('invoice.create', key(studentId)),
      cmd('invoice.cancel', key(studentId)),
      cmd('invoice.uncancel', key(studentId)),
      cmd('invoice.adjust', { ...key(studentId), delta: '1.00', reason: 'x' }),
    ]) {
      expect(await one(cashier, c)).toMatchObject({ status: 'rejected', code: 'forbidden' });
    }
  });
});
