import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { FeeReminderJob } from '../../src/notifications/fee-reminder.job';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyGet, familyToken } from '../support/family';
import { seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

/** 17:00 in Cairo, winter time (UTC+2). */
const at = (day: string, hour = 15) => new Date(`${day}T${String(hour).padStart(2, '0')}:00:00Z`);

describe('fee reminders', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let job: FeeReminderJob;
  let nowMs = Date.parse('2026-12-10T10:00:00Z');

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: CLOCK, value: () => nowMs }] }));
    redis = new Redis(loadEnv().REDIS_URL);
    job = app.get(FeeReminderJob);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    nowMs = Date.parse('2026-12-10T10:00:00Z');
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const applied = async (token: string, type: string, payload: object) => {
    expect((await postCommands(app, token, [cmd(type, payload)])).body.results[0]).toMatchObject({ status: 'applied' });
  };
  /** A teacher whose student owes December (250.00; due on the 31st, late from 6 January with five days' grace). */
  async function world(fields: object = { feeReminders: true }, month = '2026-12') {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    await applied(a.accessToken, 'profile.patch', { fields: { graceDays: 5, ...fields } });
    await applied(a.accessToken, 'invoice.create', { studentId: s.studentId, month });
    return { ...a, ...s };
  }
  const reminders = async () =>
    (await tdb.owner.query("select student_id, audience, contains_money, title, body, data, dedupe_key from notifications where kind = 'fees_due' order by created_at, dedupe_key")).rows;
  /** The days from `from`, `n` of them, on which something was sent. */
  async function daysSent(from: string, n: number): Promise<string[]> {
    const out: string[] = [];
    for (let i = 0; i < n; i++) {
      const day = new Date(Date.parse(`${from}T00:00:00Z`) + i * 86_400_000).toISOString().slice(0, 10);
      if ((await job.runOnce(at(day))).sent > 0) out.push(day);
    }
    return out;
  }

  it('two days before the month is due, when it is late, and weekly after it, four times and no more', async () => {
    const w = await world({ feeReminders: true, payWallet: '01012345678' });
    expect(await daysSent('2026-12-20', 55)).toEqual(['2026-12-29', '2027-01-06', '2027-01-13', '2027-01-20', '2027-01-27']);
    const rows = await reminders();
    expect(rows[0]).toMatchObject({
      student_id: w.studentId,
      audience: 'parent',
      contains_money: true,
      title: 'تذكير بالمصاريف',
      data: { studentId: w.studentId, month: '2026-12' },
      dedupe_key: `fees_due|${w.studentId}|2026-12-29`,
    });
    expect(rows[0].body).toMatch(/^مصاريف ديسمبر 2026 لـ.+: المتبقي 250 ج\.م\. آخر ميعاد الثلاثاء 5 يناير\. للتحويل: محفظة 01012345678\. لو اتدفعت خلاص، بلّغوا .+\.$/);
    // Late: no «last day» any more.
    expect(rows[1].body).not.toContain('آخر ميعاد');
  });

  it('for who collects at the start of the month: the day the invoices come out, then when it is late', async () => {
    await world({ feeReminders: true, billDay: 1 });
    expect(await daysSent('2026-11-25', 45)).toEqual(['2026-12-01', '2026-12-07', '2026-12-14', '2026-12-21', '2026-12-28']);
    expect((await reminders())[0].body).toContain('آخر ميعاد الأحد 6 ديسمبر');
  });

  it('off until the teacher turns it on, and not before five in the afternoon', async () => {
    const w = await world({});
    expect(await job.runOnce(at('2026-12-29'))).toEqual({ tenants: 1, sent: 0, failed: [] });
    await applied(w.accessToken, 'profile.patch', { fields: { feeReminders: true } });
    expect((await job.runOnce(at('2026-12-29', 14))).sent).toBe(0);
    // Two processes at once, and again later the same day: one message.
    const [r1, r2] = await Promise.all([job.runOnce(at('2026-12-29')), job.runOnce(at('2026-12-29'))]);
    expect(r1.sent + r2.sent).toBe(1);
    expect((await job.runOnce(at('2026-12-29', 20))).sent).toBe(0);
    expect(await reminders()).toHaveLength(1);
  });

  it('whoever paid hears nothing; whoever paid a part hears what is left', async () => {
    const w = await world();
    await applied(w.accessToken, 'payment.record', { studentId: w.studentId, month: '2026-12', amount: '100.00' });
    expect((await job.runOnce(at('2026-12-29'))).sent).toBe(1);
    expect((await reminders())[0].body).toContain('المتبقي 150 ج.م');
    await applied(w.accessToken, 'payment.record', { studentId: w.studentId, month: '2026-12', amount: '150.00' });
    expect(await daysSent('2027-01-01', 30)).toEqual([]);
  });

  it('two months in one message, and a month that is not due yet is not in it', async () => {
    const w = await world({ feeReminders: true }, '2026-11');
    // November is late from 6 December. December was issued, and nobody is asked for it before its end.
    await applied(w.accessToken, 'invoice.create', { studentId: w.studentId, month: '2026-12' });
    expect((await job.runOnce(at('2026-12-13'))).sent).toBe(1);
    expect((await reminders())[0].body).toContain('مصاريف نوفمبر 2026 لـ');
    expect((await job.runOnce(at('2026-12-29'))).sent).toBe(1);
    const both = (await reminders()).at(-1);
    expect(both.body).toContain('مصاريف نوفمبر 2026 وديسمبر 2026');
    expect(both.body).toContain('المتبقي 500 ج.م');
    expect(both.data.month).toBe('2026-12');
  });

  it('not when his credit covers it, and not about a student who left', async () => {
    const w = await world();
    await tdb.owner.query('insert into student_credits (student_id, tenant_id, balance) values ($1, $2, 250) on conflict (student_id) do update set balance = 250', [w.studentId, w.tenantId]);
    expect((await job.runOnce(at('2026-12-29'))).sent).toBe(0);
    await tdb.owner.query('update student_credits set balance = 100');
    expect((await job.runOnce(at('2026-12-29'))).sent).toBe(1);
    await applied(w.accessToken, 'student.patch', { id: w.studentId, fields: { status: 'inactive' } });
    expect(await daysSent('2027-01-06', 1)).toEqual([]);
  });

  it('the parent reads it and may mute it; the student never hears of it', async () => {
    const w = await world();
    const parent = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const student = await familyToken(app, w.accessToken, w.studentId, 'student');
    await job.runOnce(at('2026-12-29'));
    const kinds = async (t: string) => (await familyGet(app, t, '/family/notifications')).body.items.map((n: { kind: string }) => n.kind);
    expect(await kinds(parent)).toEqual(['fees_due']);
    expect(await kinds(student)).toEqual([]);
    expect((await familyGet(app, parent, '/family/notification-preferences')).body.available).toContain('fees_due');
    expect((await familyGet(app, student, '/family/notification-preferences')).body.available).not.toContain('fees_due');
  });
});
