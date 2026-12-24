import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { InvoiceJob } from '../../src/money/invoice-job';
import { invoiceId } from '../../src/money/money-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const cardCode = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');

describe('InvoiceJob (monthly invoice job)', () => {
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

  const lastSeq = async (tenantId: string) => Number((await tdb.owner.query('select last_seq from tenant_sync_state where tenant_id = $1', [tenantId])).rows[0]?.last_seq ?? 0);
  const count = async (q: string, params: unknown[] = []) => (await tdb.owner.query(`select count(*)::int as n from (${q}) x`, params)).rows[0].n as number;
  const invoicesOf = (tenantId: string) => count('select 1 from invoices where tenant_id = $1', [tenantId]);

  let emailN = 0;
  /** A teacher with `n` students in one 250.00 monthly group, all joined `joinDate`. */
  async function teacher(n = 1, opts: { joinDate?: string; timezone?: string; price?: string } = {}) {
    const a = await signupTeacher(app, `t${++emailN}-${randomUUID().slice(0, 6)}@mail.com`);
    const joinDate = opts.joinDate ?? '2026-11-01';
    const first = await seedBillableStudent(app, a.accessToken, { price: opts.price ?? '250.00', joinDate });
    const studentIds = [first.studentId];
    for (let i = 1; i < n; i++) studentIds.push(await addStudent(a.accessToken, first.groupId, joinDate));
    if (opts.timezone) await tdb.owner.query('update teacher_profiles set timezone = $1 where tenant_id = $2', [opts.timezone, a.tenantId]);
    return { a, groupId: first.groupId, studentIds };
  }
  async function addStudent(token: string, groupId: string, joinDate: string): Promise<string> {
    const id = randomUUID();
    const { body } = await postCommands(app, token, [cmd('student.create', { id, cardCode: cardCode(), name: 'Student', groupId, joinDate })]);
    if (body.results[0].status !== 'applied') throw new Error(`student.create failed: ${JSON.stringify(body.results[0])}`);
    return id;
  }

  describe('Review Focus 4: tenant time zone on bill day (25)', () => {
    it('Cairo winter (UTC+2): 2026-11-24T21:59Z → no November invoice; 22:00Z → created', async () => {
      const { a, studentIds } = await teacher(1);
      expect(await job.runOnce(new Date('2026-11-24T21:59:00Z'))).toEqual({ tenants: 1, created: 0, failed: [] });
      expect(await invoiceOf(tdb, a.tenantId, studentIds[0], '2026-11')).toBeUndefined();

      expect(await job.runOnce(new Date('2026-11-24T22:00:00Z'))).toEqual({ tenants: 1, created: 1, failed: [] });
      expect(await invoiceOf(tdb, a.tenantId, studentIds[0], '2026-11')).toMatchObject({ origin: 'job', net: '250.00', status: 'pending' });
      const audit = await tdb.owner.query("select actor_type, actor_id, entity_id from audit_log where action = 'invoice.generated'");
      expect(audit.rows).toEqual([{ actor_type: 'system', actor_id: null, entity_id: invoiceId(studentIds[0], '2026-11') }]);
    });

    it('Cairo summer DST (UTC+3): 2026-07-24T20:59Z → none; 21:00Z → created (two tenants)', async () => {
      const t1 = await teacher(1, { joinDate: '2026-07-01' });
      const t2 = await teacher(1, { joinDate: '2026-07-01' });
      expect(await job.runOnce(new Date('2026-07-24T20:59:00Z'))).toEqual({ tenants: 2, created: 0, failed: [] });
      expect(await count('select 1 from invoices')).toBe(0);

      expect(await job.runOnce(new Date('2026-07-24T21:00:00Z'))).toEqual({ tenants: 2, created: 2, failed: [] });
      expect(await invoiceOf(tdb, t1.a.tenantId, t1.studentIds[0], '2026-07')).toMatchObject({ origin: 'job', net: '250.00' });
      expect(await invoiceOf(tdb, t2.a.tenantId, t2.studentIds[0], '2026-07')).toMatchObject({ origin: 'job', net: '250.00' });
    });

    it('Asia/Dubai (UTC+4) at 2026-11-24T20:00Z (00:00 local on the 25th) → created; Cairo at the same instant → not', async () => {
      const dubai = await teacher(1, { timezone: 'Asia/Dubai' });
      const cairo = await teacher(1);
      expect(await job.runOnce(new Date('2026-11-24T20:00:00Z'))).toEqual({ tenants: 2, created: 1, failed: [] });
      expect(await invoiceOf(tdb, dubai.a.tenantId, dubai.studentIds[0], '2026-11')).toMatchObject({ origin: 'job' });
      expect(await invoiceOf(tdb, cairo.a.tenantId, cairo.studentIds[0], '2026-11')).toBeUndefined();
    });
  });

  describe('Review Focus 4: idempotency', () => {
    const now = new Date('2026-11-25T08:00:00Z');

    it('a second run with the same now creates nothing and leaves last_seq and the audit count unchanged', async () => {
      const { a } = await teacher(3);
      expect(await job.runOnce(now)).toEqual({ tenants: 1, created: 3, failed: [] });
      const seq = await lastSeq(a.tenantId);
      const audits = await count('select 1 from audit_log');
      expect(await job.runOnce(now)).toEqual({ tenants: 1, created: 0, failed: [] });
      expect(await lastSeq(a.tenantId)).toBe(seq);
      expect(await count('select 1 from audit_log')).toBe(audits);
    });

    it('two concurrent runs create each invoice once (one invoice.generated audit per student)', async () => {
      const { a } = await teacher(4);
      const [r1, r2] = await Promise.all([job.runOnce(now), job.runOnce(now)]);
      expect(r1.created + r2.created).toBe(4);
      expect([r1.failed, r2.failed]).toEqual([[], []]);
      expect(await invoicesOf(a.tenantId)).toBe(4);
      expect(await count("select 1 from audit_log where action = 'invoice.generated'")).toBe(4);
    });
  });

  describe('Review Focus 4: crash mid-tenant', () => {
    it("a failure at tenant B's 2nd invoice rolls B back (0 invoices), A completes, failed [B]; a rerun completes B without touching A", async () => {
      const t1 = await teacher(3);
      const t2 = await teacher(3);
      const [A, B] = [t1, t2].sort((x, y) => (x.a.tenantId < y.a.tenantId ? -1 : 1)).map((t) => t.a.tenantId);
      const now = new Date('2026-11-25T08:00:00Z');
      const res = await job.runOnce(now, {
        onInvoice: (tenantId, n) => {
          if (tenantId === B && n === 2) throw new Error('injected failure');
        },
      });
      expect(res).toEqual({ tenants: 2, created: 3, failed: [B] });
      expect(await invoicesOf(A)).toBe(3);
      expect(await invoicesOf(B)).toBe(0);

      const seqA = await lastSeq(A);
      expect(await job.runOnce(now)).toEqual({ tenants: 2, created: 3, failed: [] });
      expect(await invoicesOf(B)).toBe(3);
      expect(await lastSeq(A)).toBe(seqA);
    });
  });

  it('catch-up: on 2026-12-03 (Cairo) a student who joined 2026-11-20 gets a half-month November invoice, no December one yet', async () => {
    const { a, studentIds } = await teacher(1, { joinDate: '2026-11-20' });
    expect(await job.runOnce(new Date('2026-12-03T08:00:00Z'))).toEqual({ tenants: 1, created: 1, failed: [] });
    expect(await invoiceOf(tdb, a.tenantId, studentIds[0], '2026-11')).toMatchObject({ origin: 'job', net: '125.00' });
    expect(await invoiceOf(tdb, a.tenantId, studentIds[0], '2026-12')).toBeUndefined();
  });

  describe('exclusions', () => {
    const now = new Date('2026-11-25T08:00:00Z');

    it('an inactive or soft-deleted student gets none', async () => {
      const { a, studentIds } = await teacher(3);
      await tdb.owner.query("update students set status = 'inactive' where id = $1", [studentIds[0]]);
      await tdb.owner.query('update students set deleted_at = now() where id = $1', [studentIds[1]]);
      expect(await job.runOnce(now)).toEqual({ tenants: 1, created: 1, failed: [] });
      expect(await invoiceOf(tdb, a.tenantId, studentIds[0], '2026-11')).toBeUndefined();
      expect(await invoiceOf(tdb, a.tenantId, studentIds[1], '2026-11')).toBeUndefined();
      expect(await invoiceOf(tdb, a.tenantId, studentIds[2], '2026-11')).toBeDefined();
    });

    it('a holiday month (calendar 0) gets none', async () => {
      const { a } = await teacher(2);
      const r = await postCommands(app, a.accessToken, [cmd('billing_calendar.set', { month: '2026-11', percent: 0 })]);
      expect(r.body.results[0].status).toBe('applied');
      expect(await job.runOnce(now)).toEqual({ tenants: 1, created: 0, failed: [] });
      expect(await invoicesOf(a.tenantId)).toBe(0);
    });

    it('a manually cancelled existing invoice stays cancelled', async () => {
      const { a, studentIds } = await teacher(1);
      const s = studentIds[0];
      for (const c of [cmd('invoice.create', { studentId: s, month: '2026-11' }), cmd('invoice.cancel', { studentId: s, month: '2026-11' })]) {
        const r = await postCommands(app, a.accessToken, [c]);
        expect(r.body.results[0].status).toBe('applied');
      }
      const before = await invoiceOf(tdb, a.tenantId, s, '2026-11');
      expect(before).toMatchObject({ status: 'cancelled', origin: 'manual' });
      const seq = await lastSeq(a.tenantId);
      expect(await job.runOnce(now)).toEqual({ tenants: 1, created: 0, failed: [] });
      expect(await invoiceOf(tdb, a.tenantId, s, '2026-11')).toEqual(before);
      expect(await lastSeq(a.tenantId)).toBe(seq);
    });

    it('I1: a free student (net 0.00) is generated paid, audited paid, and never reported overdue', async () => {
      const { a, studentIds } = await teacher(1, { joinDate: '2026-07-01' });
      await tdb.owner.query("update students set discount_type = 'free' where id = $1", [studentIds[0]]);
      expect(await job.runOnce(new Date('2026-07-25T08:00:00Z'))).toEqual({ tenants: 1, created: 1, failed: [] });
      expect(await invoiceOf(tdb, a.tenantId, studentIds[0], '2026-07')).toMatchObject({ net: '0.00', collected: '0.00', status: 'paid' });
      const audit = await tdb.owner.query("select data from audit_log where action = 'invoice.generated'");
      expect(audit.rows).toEqual([{ data: expect.objectContaining({ after: { gross: '250.00', discount: '250.00', net: '0.00', collected: '0.00', status: 'paid' } }) }]);
      // July is long past its due date: a pending net-0 invoice would count as overdue.
      const report = await request(app.getHttpServer()).get('/reports/money?month=2026-07').set({ Authorization: `Bearer ${a.accessToken}` });
      expect(report.body).toMatchObject({ expected: '0.00', outstanding: '0.00', counts: { invoices: 1, paid: 1, pending: 0, overdue: 0 } });
    });

    it('a suspended tenant still gets invoices', async () => {
      const { a } = await teacher(2);
      await tdb.owner.query("update tenants set status = 'suspended' where id = $1", [a.tenantId]);
      expect(await job.runOnce(now)).toEqual({ tenants: 1, created: 2, failed: [] });
      expect(await invoicesOf(a.tenantId)).toBe(2);
    });
  });

  describe('Review Focus 5: payments racing the job', () => {
    it('payment.record (2026-11, 250.00) racing runOnce → one invoice, paid, net 250.00; the first path owns origin', async () => {
      const { a, studentIds } = await teacher(1);
      const s = studentIds[0];
      const [pr, jr] = await Promise.all([
        postCommands(app, a.accessToken, [cmd('payment.record', { studentId: s, month: '2026-11', amount: '250.00' })]),
        job.runOnce(new Date('2026-11-25T08:00:00Z')),
      ]);
      expect(pr.body.results[0]).toMatchObject({ status: 'applied', entityId: invoiceId(s, '2026-11') });
      expect(jr.failed).toEqual([]);
      expect(await invoicesOf(a.tenantId)).toBe(1);
      const inv = await invoiceOf(tdb, a.tenantId, s, '2026-11');
      expect(inv).toMatchObject({ id: invoiceId(s, '2026-11'), net: '250.00', collected: '250.00', status: 'paid' });
      // The path that created the invoice owns origin and the creation audit; the other never rewrites it.
      const created = await tdb.owner.query("select action, data->>'origin' as origin from audit_log where action in ('invoice.generated', 'invoice.created')");
      expect(created.rows).toHaveLength(1);
      expect(created.rows[0]).toEqual(inv!.origin === 'job' ? { action: 'invoice.generated', origin: 'job' } : { action: 'invoice.created', origin: 'payment' });
      expect(jr.created).toBe(inv!.origin === 'job' ? 1 : 0);
      expect(await count("select 1 from sync_changes where entity = 'invoices' and entity_id = $1", [inv!.id])).toBe(1);
    });

    it('two concurrent batches each paying 125.00 on a missing month → one invoice, collected 250.00, paid', async () => {
      const { a, studentIds } = await teacher(2);
      const s = studentIds[1];
      const pay = () => postCommands(app, a.accessToken, [cmd('payment.record', { studentId: s, month: '2026-11', amount: '125.00' })]);
      const [r1, r2] = await Promise.all([pay(), pay()]);
      expect([r1.body.results[0].status, r2.body.results[0].status]).toEqual(['applied', 'applied']);
      expect(await invoicesOf(a.tenantId)).toBe(1);
      expect(await invoiceOf(tdb, a.tenantId, s, '2026-11')).toMatchObject({ origin: 'payment', collected: '250.00', status: 'paid' });
    });
  });
});

describe('InvoiceScheduler', () => {
  let tdb: TestDb;
  let app: INestApplication | undefined;

  beforeAll(async () => {
    tdb = await createTestDb();
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);

  it('when enabled, runs runOnce(new Date(clock())) repeatedly on the interval and never concurrently', async () => {
    const fixed = Date.parse('2026-11-25T08:00:00Z');
    let active = 0;
    let maxActive = 0;
    const calls: Date[] = [];
    const fake = {
      runOnce: jest.fn(async (now: Date) => {
        calls.push(now);
        active++;
        maxActive = Math.max(maxActive, active);
        await new Promise((r) => setTimeout(r, 250)); // longer than the interval: ticks overlap
        active--;
        return { tenants: 0, created: 0, failed: [] };
      }),
    };
    ({ app } = await createTestApp(tdb, {
      env: { INVOICE_JOB_ENABLED: true, INVOICE_JOB_INTERVAL_MS: 100 },
      overrides: [
        { token: InvoiceJob, value: fake },
        { token: CLOCK, value: () => fixed },
      ],
    }));
    await new Promise((r) => setTimeout(r, 900));
    expect(calls.length).toBeGreaterThanOrEqual(2);
    expect(maxActive).toBe(1);
    expect(calls.every((d) => d.getTime() === fixed)).toBe(true);

    await app.close();
    app = undefined;
    const after = calls.length;
    await new Promise((r) => setTimeout(r, 300));
    expect(calls.length).toBe(after);
  });

  it('makes the invoices of a list just added within seconds, in one run, and none for who starts next month', async () => {
    ({ app } = await createTestApp(tdb, {
      env: { INVOICE_JOB_ENABLED: true, INVOICE_JOB_INTERVAL_MS: 3_600_000 },
      overrides: [{ token: CLOCK, value: () => Date.parse('2026-11-25T08:00:00Z') }],
    }));
    const run = jest.spyOn(app.get(InvoiceJob), 'runFor');
    const t = await signupTeacher(app, `soon-${randomUUID()}@test.local`);
    const { groupId } = await seedBillableStudent(app, t.accessToken, { price: '200.00', joinDate: '2026-12-01' });
    const add = (joinDate: string) => cmd('student.create', { id: randomUUID(), cardCode: cardCode(), name: 'Student', groupId, joinDate });
    const r = await postCommands(app, t.accessToken, [add('2026-11-01'), add('2026-11-01'), add('2026-11-20')]);
    expect(r.body.results.map((x) => x.status)).toEqual(['applied', 'applied', 'applied']);
    const nets = async () => (await tdb.owner.query<{ net: string }>('select net from invoices where tenant_id = $1 order by net', [t.tenantId])).rows.map((x) => x.net);
    expect(await nets()).toEqual([]);
    for (let i = 0; i < 40 && (await nets()).length === 0; i++) await new Promise((res) => setTimeout(res, 200));
    // Who joined after the middle of the month pays half of it; who starts in December owes nothing yet.
    expect(await nets()).toEqual(['100.00', '200.00', '200.00']);
    expect(run).toHaveBeenCalledTimes(1);

    // Closing the server drops a run that has not started.
    await postCommands(app, t.accessToken, [add('2026-11-01')]);
    await app.close();
    app = undefined;
    await new Promise((res) => setTimeout(res, 2300));
    expect(run).toHaveBeenCalledTimes(1);
  });

  it('is off in the test app by default', async () => {
    const fake = { runOnce: jest.fn(async () => ({ tenants: 0, created: 0, failed: [] })) };
    ({ app } = await createTestApp(tdb, { overrides: [{ token: InvoiceJob, value: fake }] }));
    await new Promise((r) => setTimeout(r, 300));
    expect(fake.runOnce).not.toHaveBeenCalled();
  });
});
