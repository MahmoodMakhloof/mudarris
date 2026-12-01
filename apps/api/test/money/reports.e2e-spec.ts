import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('GET /reports/money', () => {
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

  const past = currentCairoMonth(-3); // long past dueOn + grace (default 5 days)
  const future = currentCairoMonth(1);
  const get = (token: string, month: string) =>
    request(app.getHttpServer()).get(`/reports/money?month=${month}`).set({ Authorization: `Bearer ${token}` });
  const apply = async (token: string, ...cmds: ReturnType<typeof cmd>[]) => {
    const { body } = await postCommands(app, token, cmds);
    for (const r of body.results) expect(r.status).toBe('applied');
  };
  const pay = (studentId: string, amount: string, month: string) => cmd('payment.record', { studentId, month, amount });

  /** nets 250/250/100, collected 250/100/0, plus a cancelled 300 invoice. */
  async function seed(month: string) {
    const a = await signupTeacher(app, 'a@mail.com');
    const s1 = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    const s2 = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    const s3 = await seedBillableStudent(app, a.accessToken, { price: '100.00' });
    const s4 = await seedBillableStudent(app, a.accessToken, { price: '300.00' });
    await apply(
      a.accessToken,
      pay(s1.studentId, '250.00', month),
      pay(s2.studentId, '100.00', month),
      cmd('invoice.create', { studentId: s3.studentId, month }),
      cmd('invoice.create', { studentId: s4.studentId, month }),
      cmd('invoice.cancel', { studentId: s4.studentId, month }),
    );
    return { a, s1, s2, s3, s4 };
  }

  it('sums expected / collected / outstanding over the non-cancelled invoices of the month', async () => {
    const { a } = await seed(future);
    const r = await get(a.accessToken, future);
    expect(r.status).toBe(200);
    expect(r.body).toEqual({
      month: future,
      expected: '600.00',
      collected: '350.00',
      outstanding: '250.00',
      overdueOutstanding: '0.00',
      creditTotal: '0.00',
      counts: { invoices: 3, paid: 1, partial: 1, pending: 1, overdue: 0, cancelled: 1 },
    });
  });

  it('an overpayment is credit, not collected; expected = collected + outstanding', async () => {
    const { a, s1 } = await seed(future);
    await apply(a.accessToken, pay(s1.studentId, '50.00', future));
    const r = await get(a.accessToken, future);
    expect(r.body).toMatchObject({ expected: '600.00', collected: '350.00', outstanding: '250.00', creditTotal: '50.00' });
  });

  it('counts overdue invoices (past dueOn + graceDays) and their remaining', async () => {
    const { a } = await seed(past);
    const r = await get(a.accessToken, past);
    expect(r.body).toMatchObject({ expected: '600.00', collected: '350.00', outstanding: '250.00', overdueOutstanding: '250.00' });
    expect(r.body.counts).toEqual({ invoices: 3, paid: 1, partial: 0, pending: 0, overdue: 2, cancelled: 1 });
  });

  it('a month without invoices is all zero', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const r = await get(a.accessToken, past);
    expect(r.body).toEqual({
      month: past,
      expected: '0.00',
      collected: '0.00',
      outstanding: '0.00',
      overdueOutstanding: '0.00',
      creditTotal: '0.00',
      counts: { invoices: 0, paid: 0, partial: 0, pending: 0, overdue: 0, cancelled: 0 },
    });
  });

  it('requires view_reports (cashier 403) and a valid month (400)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier' });
    expect((await get(cashier, past)).status).toBe(403);
    for (const bad of ['2026-13', '2026-1', 'abc', '']) {
      const r = await get(a.accessToken, bad);
      expect(r.status).toBe(400);
      expect(r.body.error.code).toBe('validation_failed');
    }
    expect((await request(app.getHttpServer()).get('/reports/money')).status).toBe(401);
  });

  it("does not see another tenant's invoices", async () => {
    await seed(future);
    const b = await signupTeacher(app, 'b@mail.com');
    expect((await get(b.accessToken, future)).body).toMatchObject({ expected: '0.00', creditTotal: '0.00' });
  });
});
