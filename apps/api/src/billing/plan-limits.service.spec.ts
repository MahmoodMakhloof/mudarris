import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { type DatabaseConnection, DummyDriver, Kysely, PostgresAdapter, PostgresIntrospector, PostgresQueryCompiler, type Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { CommandRejection } from '../sync/commands/command.types';
import { loadBillingSummaries } from './billing-summary.feed';
import { MemPlans, MemSubRepo, TRX } from './mem-billing.testkit';
import { isOfflineCommand, OFFLINE_SKEW_MS, PlanLimitError, PlanLimitsService } from './plan-limits.service';
import { StudentLimitGuard } from './student-limit.guard';
import type { SubState } from './subscription-machine';
import { SubscriptionService, type UsageCounter } from './subscription.service';

const T = 't1';
function make(state: Partial<SubState>, counts = { students: 0, assistants: 0 }) {
  const repo = new MemSubRepo(state);
  const counter: UsageCounter = { count: async () => ({ ...counts }) };
  const plans = new MemPlans();
  const subs = new SubscriptionService(repo, counter, plans);
  return { svc: new PlanLimitsService(subs, counter, plans), counts, repo, plans };
}
const refused = async (p: Promise<unknown>) => (await p.then(() => null, (e: unknown) => e)) as PlanLimitError | null;

describe('PlanLimitsService.assertCanCreate', () => {
  it('Basic: 119 allowed, 120 refused with limit/used', async () => {
    const { svc, counts } = make({ status: 'active', planCode: 'basic' });
    counts.students = 119;
    await expect(svc.assertCanCreate(TRX, T, 'student')).resolves.toEqual({ overLimit: false });
    counts.students = 120;
    const e = await refused(svc.assertCanCreate(TRX, T, 'student'));
    expect(e).toBeInstanceOf(PlanLimitError);
    expect(e).toMatchObject({ code: 'plan_limit_reached', resource: 'student', limit: 120, used: 120 });
  });

  it('Pro: 399 allowed, 400 refused', async () => {
    const { svc, counts } = make({ status: 'active', planCode: 'pro' });
    counts.students = 399;
    await expect(svc.assertCanCreate(TRX, T, 'student')).resolves.toEqual({ overLimit: false });
    counts.students = 400;
    expect(await refused(svc.assertCanCreate(TRX, T, 'student'))).toMatchObject({ code: 'plan_limit_reached', limit: 400 });
  });

  it('Center is unlimited for students', async () => {
    const { svc } = make({ status: 'active', planCode: 'center' }, { students: 100000, assistants: 0 });
    await expect(svc.assertCanCreate(TRX, T, 'student')).resolves.toEqual({ overLimit: false });
  });

  it('assistants: Basic with 1 used refused, 0 allowed; Center 15', async () => {
    const b = make({ status: 'active', planCode: 'basic' }, { students: 0, assistants: 0 });
    await expect(b.svc.assertCanCreate(TRX, T, 'assistant')).resolves.toEqual({ overLimit: false });
    b.counts.assistants = 1;
    expect(await refused(b.svc.assertCanCreate(TRX, T, 'assistant'))).toMatchObject({ code: 'plan_limit_reached', resource: 'assistant', limit: 1, used: 1 });
    const c = make({ status: 'active', planCode: 'center' }, { students: 0, assistants: 14 });
    await expect(c.svc.assertCanCreate(TRX, T, 'assistant')).resolves.toEqual({ overLimit: false });
    c.counts.assistants = 15;
    expect(await refused(c.svc.assertCanCreate(TRX, T, 'assistant'))).toMatchObject({ limit: 15 });
  });

  it('a trial has the limits of the plan sign-up put it on', async () => {
    const { svc, counts } = make({ status: 'trial', planCode: 'basic' });
    counts.students = 119;
    await expect(svc.assertCanCreate(TRX, T, 'student')).resolves.toEqual({ overLimit: false });
    counts.students = 120;
    expect(await refused(svc.assertCanCreate(TRX, T, 'student'))).toMatchObject({ limit: 120 });
    await expect(svc.limitsFor(TRX, T)).resolves.toEqual({ planName: 'أساسي', maxStudents: 120, maxAssistants: 1, status: 'trial' });
  });

  it('a limit the admin changes applies to the next create', async () => {
    const { svc, counts, plans } = make({ status: 'active', planCode: 'basic' });
    counts.students = 120;
    expect(await refused(svc.assertCanCreate(TRX, T, 'student'))).toMatchObject({ limit: 120 });
    plans.set('basic', { maxStudents: 150 });
    await expect(svc.assertCanCreate(TRX, T, 'student')).resolves.toEqual({ overLimit: false });
    plans.set('basic', { maxStudents: null });
    counts.students = 5000;
    await expect(svc.assertCanCreate(TRX, T, 'student')).resolves.toEqual({ overLimit: false });
  });

  it('suspended refuses student, assistant and group creation, even offline', async () => {
    const { svc } = make({ status: 'suspended', planCode: 'pro' });
    for (const r of ['student', 'assistant', 'group'] as const) {
      expect(await refused(svc.assertCanCreate(TRX, T, r))).toMatchObject({ code: 'subscription_suspended', resource: r });
      expect(await refused(svc.assertCanCreate(TRX, T, r, { offline: true }))).toMatchObject({ code: 'subscription_suspended' });
    }
  });

  it('past_due keeps full functionality', async () => {
    const { svc } = make({ status: 'past_due', planCode: 'basic' }, { students: 5, assistants: 0 });
    await expect(svc.assertCanCreate(TRX, T, 'student')).resolves.toEqual({ overLimit: false });
  });

  it('groups are never limited when not suspended', async () => {
    const { svc } = make({ status: 'active', planCode: 'basic' }, { students: 9999, assistants: 9999 });
    await expect(svc.assertCanCreate(TRX, T, 'group')).resolves.toEqual({ overLimit: false });
  });

  it('offline create past the limit is accepted and flagged; online stays refused until usage drops', async () => {
    const { svc, counts } = make({ status: 'active', planCode: 'basic' });
    counts.students = 120;
    await expect(svc.assertCanCreate(TRX, T, 'student', { offline: true })).resolves.toEqual({ overLimit: true });
    counts.students = 121; // the flagged create landed
    expect(await refused(svc.assertCanCreate(TRX, T, 'student'))).toMatchObject({ code: 'plan_limit_reached', used: 121 });
    counts.students = 120; // still at the limit
    expect(await refused(svc.assertCanCreate(TRX, T, 'student'))).not.toBeNull();
    counts.students = 119; // archiving one frees a seat
    await expect(svc.assertCanCreate(TRX, T, 'student')).resolves.toEqual({ overLimit: false });
  });

  it('offline over-limit creates are capped at limit + max(5, ceil(10%)): Basic 120 -> 131 accepted, 132 refused', async () => {
    const { svc, counts } = make({ status: 'active', planCode: 'basic' });
    counts.students = 131;
    await expect(svc.assertCanCreate(TRX, T, 'student', { offline: true })).resolves.toEqual({ overLimit: true });
    counts.students = 132;
    expect(await refused(svc.assertCanCreate(TRX, T, 'student', { offline: true }))).toMatchObject({ code: 'plan_limit_reached', limit: 120, used: 132 });
    // small limits get the 5-seat floor: Basic assistants (limit 1) -> up to 5 used accepted, 6 refused
    const a = make({ status: 'active', planCode: 'basic' }, { students: 0, assistants: 5 });
    await expect(a.svc.assertCanCreate(TRX, T, 'assistant', { offline: true })).resolves.toEqual({ overLimit: true });
    a.counts.assistants = 6;
    expect(await refused(a.svc.assertCanCreate(TRX, T, 'assistant', { offline: true }))).toMatchObject({ code: 'plan_limit_reached' });
  });

  it('cancelled refuses student, assistant and group creation like suspended (offline too)', async () => {
    const { svc } = make({ status: 'cancelled', planCode: 'pro' });
    for (const r of ['student', 'assistant', 'group'] as const) {
      expect(await refused(svc.assertCanCreate(TRX, T, r))).toMatchObject({ code: 'subscription_suspended', resource: r });
      expect(await refused(svc.assertCanCreate(TRX, T, r, { offline: true }))).toMatchObject({ code: 'subscription_suspended' });
    }
  });

  it('limit checks read the subscription without locking it (lock-order rule)', async () => {
    const { svc, repo } = make({ status: 'active', planCode: 'pro' });
    await svc.assertCanCreate(TRX, T, 'student');
    expect(repo.lockLog).toEqual(['sub_read']);
  });

  it('offline under the limit is not flagged', async () => {
    const { svc, counts } = make({ status: 'active', planCode: 'basic' });
    counts.students = 10;
    await expect(svc.assertCanCreate(TRX, T, 'student', { offline: true })).resolves.toEqual({ overLimit: false });
  });

  it('REST error body carries the contract fields', () => {
    const r = new PlanLimitError('plan_limit_reached', 'student', 120, 120).toHttp();
    expect(r.getStatus()).toBe(403);
    expect(r.getResponse()).toMatchObject({ code: 'plan_limit_reached', details: { resource: 'student', limit: 120, used: 120, upgrade_hint: 'upgrade_plan' } });
  });
});

describe('isOfflineCommand', () => {
  const now = new Date('2026-12-04T10:00:00Z');
  it('is offline only when clientTs is more than 60s old', () => {
    expect(OFFLINE_SKEW_MS).toBe(60_000);
    expect(isOfflineCommand(new Date(now.getTime() - 60_000), now)).toBe(false);
    expect(isOfflineCommand(new Date(now.getTime() - 60_001), now)).toBe(true);
    expect(isOfflineCommand(new Date(now.getTime() + 5_000), now)).toBe(false);
  });
});

/** Kysely that records SQL and returns canned rows (no Postgres). */
function fakeDb(rows: unknown[] = []) {
  const sqls: string[] = [];
  class D extends DummyDriver {
    async acquireConnection(): Promise<DatabaseConnection> {
      return {
        executeQuery: async (q: { sql: string }) => (sqls.push(q.sql), { rows } as never),
        streamQuery: async function* () {},
      };
    }
  }
  const db = new Kysely<DB>({
    dialect: { createAdapter: () => new PostgresAdapter(), createDriver: () => new D(), createIntrospector: (d) => new PostgresIntrospector(d), createQueryCompiler: () => new PostgresQueryCompiler() },
  });
  return { db: db as unknown as Transaction<DB>, sqls };
}

describe('StudentLimitGuard', () => {
  const live = new Date('2026-12-04T10:00:00Z');
  function guard(assert: PlanLimitsService['assertCanCreate']) {
    const enqueue = jest.fn(async () => ({ id: 'n', deliveries: 0 }));
    const g = new StudentLimitGuard({ assertCanCreate: assert } as unknown as PlanLimitsService, { enqueue } as never);
    g.clock = () => live;
    return { g, enqueue };
  }

  it('passes offline only when clientTs is stale; maps refusals to CommandRejection', async () => {
    const calls: unknown[] = [];
    const { g } = guard(async (_t, _i, _r, o) => (calls.push(o), { overLimit: false }));
    await g.check({ trx: TRX, tenantId: T, clientTs: new Date(live.getTime() - 5_000) });
    await g.check({ trx: TRX, tenantId: T, clientTs: new Date(live.getTime() - 3_600_000) });
    expect(calls).toEqual([{ offline: false }, { offline: true }]);

    const { g: g2 } = guard(async () => {
      throw new PlanLimitError('plan_limit_reached', 'student', 120, 120);
    });
    const e = await g2.check({ trx: TRX, tenantId: T, clientTs: live }).catch((x: unknown) => x);
    expect(e).toBeInstanceOf(CommandRejection);
    expect((e as CommandRejection).code).toBe('plan_limit_reached');
    const { g: g3 } = guard(async () => {
      throw new PlanLimitError('subscription_suspended', 'student', null, null);
    });
    expect(((await g3.check({ trx: TRX, tenantId: T, clientTs: live }).catch((x: unknown) => x)) as CommandRejection).code).toBe('subscription_suspended');
  });

  it('flag sets over_limit_at and alerts once per Cairo day (dedupe key); no-op when not over', async () => {
    const { db, sqls } = fakeDb();
    const { g, enqueue } = guard(async () => ({ overLimit: true }));
    await g.flag({ trx: db, tenantId: T }, 's1', false);
    expect(sqls).toHaveLength(0);
    expect(enqueue).not.toHaveBeenCalled();
    await g.flag({ trx: db, tenantId: T }, 's1', true);
    expect(sqls[0]).toMatch(/update "students" set "over_limit_at" = coalesce\(over_limit_at, \$1\)/);
    expect(enqueue).toHaveBeenCalledWith(db, T, expect.objectContaining({ recipient: 'staff', kind: 'plan_limit', dedupeKey: 'plan_limit|2026-12-04' }), live);
    // 23:30 UTC is already the next day in Cairo.
    g.clock = () => new Date('2026-12-04T23:30:00Z');
    await g.flag({ trx: db, tenantId: T }, 's2', true);
    expect((enqueue.mock.calls[1] as unknown[])[2]).toMatchObject({ dedupeKey: 'plan_limit|2026-12-05' });
  });
});

describe('billing summary feed view', () => {
  const row = (o: object) => ({
    tenant_id: 't1', plan_code: 'center', status: 'active', trial_ends_at: null, current_period_end: new Date('2027-01-01T00:00:00Z'),
    max_students: null, max_assistants: 15, cancel_at_period_end: true, past_due_since: null, ...o,
  });
  it('is camelCase, ISO dates, null maxStudents for center, no usage', async () => {
    const { db } = fakeDb([row({})]);
    const v = (await loadBillingSummaries(db, ['t1'])).get('t1');
    expect(v).toEqual({
      id: 't1', planCode: 'center', status: 'active', trialEndsAt: null, currentPeriodEnd: '2027-01-01T00:00:00.000Z',
      cancelAtPeriodEnd: true, pastDueSince: null, maxStudents: null, maxAssistants: 15,
    });
  });
  it('empty ids short-circuits', async () => {
    const { db, sqls } = fakeDb();
    expect((await loadBillingSummaries(db, [])).size).toBe(0);
    expect(sqls).toHaveLength(0);
  });
});

describe('anti-goal guard: never block payment, attendance, homework, exam results', () => {
  const files = ['money/payment.commands.ts', 'sessions/attendance.commands.ts', 'sessions/homework.commands.ts', 'sessions/session-commands.ts', 'exams/result.commands.ts', 'exams/essay.commands.ts', 'exams/exam.commands.ts'];
  it.each(files)('%s does not reference plan limits', (f) => {
    const src = readFileSync(join(__dirname, '..', f), 'utf8');
    expect(src).not.toMatch(/assertCanCreate|PlanLimitsService|StudentLimitGuard|plan_limit|subscription_suspended/);
  });
});
