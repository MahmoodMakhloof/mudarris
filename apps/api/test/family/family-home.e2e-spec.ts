import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import type { KyselyPlugin } from 'kysely';
import Redis from 'ioredis';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { FamilyReadService } from '../../src/family/family-read.service';
import { AMOUNT_KEYS } from '../../src/family/views/money.student';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { deepKeys, deepStrings, familyGet, familyToken } from '../support/family';
import { seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const MONEY_RE = /^-?\d{1,10}\.\d{2}$/;

describe('family home (one round trip)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let nowMs = Date.parse('2026-12-10T10:00:00Z');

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
    nowMs = Date.parse('2026-12-10T10:00:00Z');
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const one = async (token: string, c: ReturnType<typeof cmd>) => {
    const r = (await postCommands(app, token, [c])).body.results[0];
    expect(r).toMatchObject({ status: 'applied' });
  };
  const mark = (w: { tenantId: string; userId: string; studentId: string; groupId: string }, table: 'attendance' | 'homework', date: string, status: string) =>
    tdb.owner.query(`insert into ${table} (id, tenant_id, student_id, group_id, date, status, marked_by, notes) values ($1,$2,$3,$4,$5,$6,$7,'n')`, [
      randomUUID(), w.tenantId, w.studentId, w.groupId, date, status, w.userId,
    ]);

  async function world() {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId, groupId } = await seedBillableStudent(app, a.accessToken, { price: '300.00', joinDate: '2025-01-01' });
    const w = { ...a, studentId, groupId };
    await one(a.accessToken, cmd('profile.patch', { fields: { graceDays: 5 } }));
    // Nov: paid 350.00 → 50.00 over, spent on Dec by itself. Dec: that and 100.00, partial.
    await one(a.accessToken, cmd('invoice.create', { studentId, month: '2026-11' }));
    await one(a.accessToken, cmd('payment.record', { studentId, month: '2026-11', amount: '350.00', method: 'cash' }));
    await one(a.accessToken, cmd('invoice.create', { studentId, month: '2026-12' }));
    await one(a.accessToken, cmd('payment.record', { studentId, month: '2026-12', amount: '100.00', method: 'instapay' }));
    for (const [d, s] of [['2026-12-01', 'present'], ['2026-12-02', 'absent'], ['2026-12-03', 'late'], ['2026-12-04', 'present'], ['2026-12-05', 'present'], ['2026-12-06', 'present'], ['2026-11-30', 'absent']])
      await mark(w, 'attendance', d, s);
    for (const [d, s] of [['2026-12-02', 'done'], ['2026-12-03', 'not_done']]) await mark(w, 'homework', d, s);
    return w;
  }

  it('parent home equals the composition of the detail routes', async () => {
    const w = await world();
    const t = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const get = async (path: string) => (await familyGet(app, t, path)).body;
    const [home, teacher, student, att, hw, money] = await Promise.all(['/family/home', '/family/teacher', '/family/student', '/family/attendance', '/family/homework', '/family/money'].map(get));
    expect(home.scope).toBe('parent');
    expect(home.today).toBe('2026-12-10');
    expect(home.month).toBe('2026-12');
    expect(home.teacher).toEqual(teacher);
    expect(home.student).toEqual(student);
    expect(home.attendance).toEqual({ counts: att.counts, lastDays: att.days.slice(0, 5).map((d: { date: string; status: string }) => ({ date: d.date, status: d.status })) });
    expect(home.attendance.counts).toEqual({ present: 4, absent: 1, late: 1 });
    expect(home.attendance.lastDays.map((d: { date: string }) => d.date)).toEqual(['2026-12-06', '2026-12-05', '2026-12-04', '2026-12-03', '2026-12-02']);
    expect(home.homework).toEqual({ counts: hw.counts, lastDays: hw.days.slice(0, 5).map((d: { date: string; status: string }) => ({ date: d.date, status: d.status })) });
    expect(home.latestExam).toBeNull();
    expect(home.money).toEqual({
      currentInvoice: money.invoices.find((i: { month: string }) => i.month === '2026-12'),
      outstandingTotal: money.outstandingTotal,
      creditBalance: money.creditBalance,
      classesLeft: money.classesLeft,
      lastPayment: money.payments.find((p: { kind: string }) => p.kind === 'payment'),
    });
    expect(home.money).toMatchObject({ creditBalance: '0.00', classesLeft: null, outstandingTotal: '150.00', currentInvoice: { month: '2026-12', paid: '150.00', remaining: '150.00' } });
    // Notes are not in the home slices; the parent walk finds money (non-vacuous).
    expect(deepKeys(home)).not.toContain('notes');
    expect(deepKeys(home)).toContain('outstandingTotal');
  });

  it('student home: subscription, no money key, deep amount-free walk; due → overdue → due', async () => {
    const w = await world();
    // Replace Dec activity with one unpaid Nov invoice scenario: new student keeps it simple.
    const a = w;
    const { studentId, groupId } = await seedBillableStudent(app, a.accessToken, { price: '300.00', joinDate: '2025-01-01' });
    await one(a.accessToken, cmd('invoice.create', { studentId, month: '2026-11' }));
    await mark({ ...a, studentId, groupId }, 'attendance', '2026-12-02', 'present');
    const t = await familyToken(app, a.accessToken, studentId, 'student');
    const assertSafe = (body: unknown) => {
      expect(deepKeys(body).filter((k) => (AMOUNT_KEYS as readonly string[]).includes(k))).toEqual([]);
      expect(deepStrings(body).filter((v) => MONEY_RE.test(v))).toEqual([]);
      expect(Object.keys(body as object)).not.toContain('money');
      expect(deepKeys(body)).not.toContain('notes');
    };

    nowMs = Date.parse('2026-12-05T21:59:00Z'); // Cairo 23:59, Dec 5 (grace 5 → still pending)
    const r1 = await familyGet(app, t, '/family/home');
    expect(r1.status).toBe(200);
    expect(r1.body.scope).toBe('student');
    expect(r1.body.subscription).toEqual({ state: 'due', month: '2026-11' });
    assertSafe(r1.body);

    nowMs = Date.parse('2026-12-05T22:00:00Z'); // Cairo Dec 6 → overdue
    const r2 = await familyGet(app, t, '/family/home', { 'If-None-Match': r1.headers.etag });
    expect(r2.status).toBe(200);
    expect(r2.body.subscription).toEqual({ state: 'overdue', month: '2026-11' });
    expect(r2.headers.etag).not.toBe(r1.headers.etag);
    assertSafe(r2.body);

    await one(a.accessToken, cmd('profile.patch', { fields: { graceDays: 10 } }));
    const r3 = await familyGet(app, t, '/family/home');
    expect(r3.body.subscription).toEqual({ state: 'due', month: '2026-11' });
    assertSafe(r3.body);

    // The parent scope for the same student does carry money.
    const p = await familyGet(app, await familyToken(app, a.accessToken, studentId, 'parent'), '/family/home');
    expect(p.body.money).toBeDefined();
    expect(p.body.subscription).toBeUndefined();
  });

  it('student with only a future invoice → subscription none', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '300.00', joinDate: '2025-01-01' });
    await one(a.accessToken, cmd('invoice.create', { studentId, month: '2027-01' }));
    const r = await familyGet(app, await familyToken(app, a.accessToken, studentId, 'student'), '/family/home');
    expect(r.body.subscription).toEqual({ state: 'none', month: null });
  });

  // R1 (2c): +1 for latestExam (one LIMIT 1 query over the ExamFamilyReads gate, whatever the number of exams).
  it('runs at most 12 queries per home request (both scopes)', async () => {
    const w = await world();
    const reads = app.get(FamilyReadService) as unknown as { db: { withPlugin(p: KyselyPlugin): unknown } };
    const original = reads.db;
    let n = 0;
    const plugin: KyselyPlugin = {
      transformQuery: (args) => {
        n++;
        return args.node;
      },
      transformResult: (args) => Promise.resolve(args.result),
    };
    for (const scope of ['parent', 'student'] as const) {
      const t = await familyToken(app, w.accessToken, w.studentId, scope);
      reads.db = original.withPlugin(plugin) as typeof original;
      n = 0;
      const r = await familyGet(app, t, '/family/home');
      reads.db = original;
      expect(r.status).toBe(200);
      expect(n).toBeGreaterThan(0);
      expect(n).toBeLessThanOrEqual(12);
    }
  });

  it('ETag: 304 on repeat; a new attendance mark → 200 with a new ETag; unknown query → 400', async () => {
    const w = await world();
    const t = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const r1 = await familyGet(app, t, '/family/home');
    expect(r1.headers.etag).toMatch(/^"f1\.[A-Za-z0-9_-]{22}"$/);
    const r2 = await familyGet(app, t, '/family/home', { 'If-None-Match': r1.headers.etag });
    expect(r2.status).toBe(304);
    expect(r2.text).toBe('');
    await mark(w, 'attendance', '2026-12-09', 'present');
    const r3 = await familyGet(app, t, '/family/home', { 'If-None-Match': r1.headers.etag });
    expect(r3.status).toBe(200);
    expect(r3.headers.etag).not.toBe(r1.headers.etag);
    expect(r3.body.attendance.lastDays[0]).toEqual({ date: '2026-12-09', status: 'present' });
    expect((await familyGet(app, t, '/family/home?studentId=x')).body.error.code).toBe('validation_failed');
  });
});
