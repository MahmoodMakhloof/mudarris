import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { CLOCK } from '../../src/common/clock';
import { formatMoney, parseMoney, sumMoney } from '../../src/common/money';
import { loadEnv } from '../../src/config/env';
import { FamilyReadService } from '../../src/family/family-read.service';
import { restoreEventId } from '../../src/money/money-ids';
import { displayStatus } from '../../src/money/ledger';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { deepKeys, familyGet, familyToken } from '../support/family';
import { seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher } from '../support/sync';

describe('family money (parent) and subscription (student)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let nowMs = Date.parse('2026-12-01T10:00:00Z');

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: CLOCK, value: () => nowMs }] }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    nowMs = Date.parse('2026-12-01T10:00:00Z');
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const one = async (token: string, c: CommandInput) => {
    const r = (await postCommands(app, token, [c])).body.results[0];
    expect(r).toMatchObject({ status: 'applied' });
    return r;
  };
  const pay = (studentId: string, month: string, amount: string, method = 'cash', clientTs?: string) =>
    cmd('payment.record', { studentId, month, amount, method }, { clientTs });

  type Inv = { id: string; month: string; status: string; paid: string; remaining: string; dueOn: string; payBy: string };
  type Pay = { id: string; kind: string; month: string | null; amount: string; method: string | null; paidOn: string };

  it('ledger scenario: counted payments only, restore shown as the original cash, paid capped at net, what was over spent on the next month', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00', joinDate: '2025-01-01' });
    const A = '2026-10';
    const B = '2026-11';
    const day1 = new Date(Date.now() - 2 * 86_400_000).toISOString().slice(0, 10);
    const at = (hhmm: string) => `${day1}T${hhmm}:00.000Z`;

    // A: P0 30.00 (knowingly voided by the reopen), P150 instapay after the reopen, P100 cash older than the reopen
    // arriving after it (voided unseen → voided_payment conflict → restored).
    const P0 = pay(studentId, A, '30.00', 'cash', at('09:00'));
    const P150 = pay(studentId, A, '150.00', 'instapay', at('12:00'));
    const R = cmd('payment.reopen', { studentId, month: A, seenCollected: '30.00', seenEventIds: [P0.commandId] }, { clientTs: at('10:00') });
    const P100 = pay(studentId, A, '100.00', 'cash', at('09:30'));
    for (const c of [P0, P150, R, P100]) await one(a.accessToken, c);
    const conflict = (await tdb.owner.query("select id, event_ids from money_conflicts where kind = 'voided_payment' and status = 'open'")).rows;
    expect(conflict).toEqual([{ id: expect.any(String), event_ids: [P100.commandId] }]);
    const restore = cmd('money_conflict.resolve', { id: conflict[0].id, action: 'restore_payment' });
    await one(a.accessToken, restore);
    const restoreId = restoreEventId(restore.commandId, P100.commandId);
    // Overpay A by 70.00 → credit 70.00; refund 20.00 → 50.00.
    const P70 = pay(studentId, A, '70.00', 'wallet');
    await one(a.accessToken, P70);
    const refund = cmd('credit.refund', { studentId, amount: '20.00', note: 'cash back' });
    await one(a.accessToken, refund);
    // B: 100.00 of 250.00, and the credit after it by itself → partial.
    const PB = pay(studentId, B, '100.00', 'cash', at('13:00'));
    await one(a.accessToken, PB);

    const t = await familyToken(app, a.accessToken, studentId, 'parent');
    const r = await familyGet(app, t, '/family/money');
    expect(r.status).toBe(200);
    expect(r.body.today).toBe('2026-12-01');
    expect(r.body.creditBalance).toBe('0.00');
    expect(r.body.classesLeft).toBeNull();

    const invoices = r.body.invoices as Inv[];
    expect(invoices.map((i) => i.month)).toEqual([B, A]);
    const [iB, iA] = invoices;
    expect(iA).toMatchObject({ status: 'paid', gross: '250.00', net: '250.00', paid: '250.00', remaining: '0.00', dueOn: '2026-10-31', mode: 'monthly', cancelReason: null });
    const grace = (await tdb.owner.query('select grace_days from teacher_profiles where tenant_id = $1', [a.tenantId])).rows[0].grace_days as number;
    expect(iB).toMatchObject({ paid: '150.00', remaining: '100.00', dueOn: '2026-11-30', status: displayStatus('partial', '2026-11-30', grace, '2026-12-01') });
    expect(r.body.outstandingTotal).toBe('100.00');

    const payments = r.body.payments as Pay[];
    const spent = payments.find((p) => p.kind === 'credit_applied')!;
    expect([...payments].sort((x, y) => (x.id < y.id ? -1 : 1))).toEqual(
      [
        { id: P150.commandId, kind: 'payment', month: A, amount: '150.00', method: 'instapay', paidOn: day1 },
        { id: restoreId, kind: 'payment', month: A, amount: '100.00', method: 'cash', paidOn: day1 },
        { id: P70.commandId, kind: 'payment', month: A, amount: '70.00', method: 'wallet', paidOn: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/) },
        { id: PB.commandId, kind: 'payment', month: B, amount: '100.00', method: 'cash', paidOn: day1 },
        { id: spent.id, kind: 'credit_applied', month: B, amount: '50.00', method: null, paidOn: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/) },
        { id: refund.commandId, kind: 'refund', month: null, amount: '20.00', method: null, paidOn: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/) },
      ].sort((x, y) => (x.id < y.id ? -1 : 1)),
    );
    // Newest first: the credit the server spent (last), the refund, then P70, then B's 13:00, A's 12:00, the restore at its original 09:30.
    expect(payments.map((p) => p.id)).toEqual([spent.id, refund.commandId, P70.commandId, PB.commandId, P150.commandId, restoreId]);
    // No reopen, no voided original, no voided P0.
    for (const id of [R.commandId, P100.commandId, P0.commandId]) expect(payments.map((p) => p.id)).not.toContain(id);

    // Cash actually held = Σ payments − Σ refunds = Σ invoice paid + credit balance.
    const sum = (xs: string[]) => sumMoney(xs.map(parseMoney));
    const held = sum(payments.filter((p) => p.kind === 'payment').map((p) => p.amount)) - sum(payments.filter((p) => p.kind === 'refund').map((p) => p.amount));
    expect(formatMoney(held)).toBe('400.00');
    expect(formatMoney(sum(invoices.map((i) => i.paid)) + parseMoney(r.body.creditBalance))).toBe('400.00');

    const keys = deepKeys(r.body);
    for (const k of ['pricing', 'origin', 'overpaid', 'lastReopenTs', 'seenEventIds', 'seenCollected', 'restoresEventId', 'actorId', 'note', 'collected', 'clientTs', 'receivedAt', 'studentId', 'groupId'])
      expect(keys).not.toContain(k);
    expect(JSON.stringify(r.body)).not.toContain('cash back');
    expect(JSON.stringify(r.body)).not.toContain('restore');
  });

  it('student scope → 403 forbidden_scope; unknown query keys → 400', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00', joinDate: '2025-01-01' });
    await one(a.accessToken, pay(studentId, '2026-11', '50.00'));
    const s = await familyToken(app, a.accessToken, studentId, 'student');
    const r = await familyGet(app, s, '/family/money');
    expect(r.status).toBe(403);
    expect(r.body).toEqual({ error: { code: 'forbidden_scope', message: expect.any(String) } });
    expect(JSON.stringify(r.body)).not.toMatch(/\d+\.\d{2}/);
    const p = await familyToken(app, a.accessToken, studentId, 'parent');
    expect((await familyGet(app, p, '/family/money?studentId=x')).body.error.code).toBe('validation_failed');
  });

  it('RF4: overdue at the Cairo grace boundary; ETag changes with no row changed; graceDays patch; student subscription follows', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '300.00', joinDate: '2025-01-01' });
    await one(a.accessToken, cmd('profile.patch', { fields: { graceDays: 5 } }));
    await one(a.accessToken, cmd('invoice.create', { studentId, month: '2026-11' }));
    const t = await familyToken(app, a.accessToken, studentId, 'parent');
    const reads = app.get(FamilyReadService);
    const studentCtx = { tenantId: a.tenantId, studentId, scope: 'student' as const, deviceId: '00000000-0000-0000-0000-000000000000' };
    const nov = (body: { invoices: Inv[] }) => body.invoices.find((i) => i.month === '2026-11')!;

    nowMs = Date.parse('2026-12-05T21:59:00Z'); // Cairo 23:59, Dec 5
    const r1 = await familyGet(app, t, '/family/money');
    expect(r1.body.today).toBe('2026-12-05');
    expect(nov(r1.body)).toMatchObject({ status: 'pending', dueOn: '2026-11-30', payBy: '2026-12-05', remaining: '300.00' });
    expect(r1.body.outstandingTotal).toBe('300.00');
    expect(await reads.subscription(studentCtx)).toEqual({ state: 'due', month: '2026-11' });
    expect((await familyGet(app, t, '/family/money', { 'If-None-Match': r1.headers.etag })).status).toBe(304);

    nowMs = Date.parse('2026-12-05T22:00:00Z'); // Cairo 00:00, Dec 6
    const r2 = await familyGet(app, t, '/family/money', { 'If-None-Match': r1.headers.etag });
    expect(r2.status).toBe(200);
    expect(r2.headers.etag).not.toBe(r1.headers.etag);
    expect(r2.body.today).toBe('2026-12-06');
    expect(nov(r2.body)).toMatchObject({ status: 'overdue', payBy: '2026-12-05' });
    expect(r2.body.outstandingTotal).toBe('300.00');
    expect(await reads.subscription(studentCtx)).toEqual({ state: 'overdue', month: '2026-11' });

    await one(a.accessToken, cmd('profile.patch', { fields: { graceDays: 10 } }));
    const r3 = await familyGet(app, t, '/family/money');
    expect(nov(r3.body)).toMatchObject({ status: 'pending', payBy: '2026-12-10' });
    expect(await reads.subscription(studentCtx)).toEqual({ state: 'due', month: '2026-11' });
  });

  it('no invoices → empty lists, zero totals; subscription none', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00', joinDate: '2025-01-01' });
    const r = await familyGet(app, await familyToken(app, a.accessToken, studentId, 'parent'), '/family/money');
    expect(r.body).toEqual({ today: '2026-12-01', creditBalance: '0.00', classesLeft: null, outstandingTotal: '0.00', payTo: null, invoices: [], payments: [] });
    expect(await app.get(FamilyReadService).subscription({ tenantId: a.tenantId, studentId, scope: 'student', deviceId: 'x' })).toEqual({ state: 'none', month: null });
  });
});
