import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { DummyDriver, Kysely, PostgresAdapter, PostgresIntrospector, PostgresQueryCompiler, type DatabaseConnection, type Transaction } from 'kysely';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import type { DB } from '../db/schema';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { CommandsService } from '../sync/commands/commands.service';
import { OnboardingHooks } from './onboarding.hooks';
import { MILESTONE_KEYS, OnboardingService } from './onboarding.service';

const T = '11111111-1111-4111-8111-111111111111';

/** In-memory Postgres stand-in: onboarding_milestones, sync_commands and savepoint snapshots. */
function fakeDb(opts: { failMilestoneInsert?: boolean } = {}) {
  let milestones = new Map<string, Date>();
  let syncCommands = new Map<string, { payload_hash: Buffer; result: unknown }>();
  const snaps: { name: string; m: Map<string, Date>; s: typeof syncCommands }[] = [];
  const log: string[] = [];
  class D extends DummyDriver {
    async acquireConnection(): Promise<DatabaseConnection> {
      return {
        streamQuery: async function* () {},
        executeQuery: async (q: { sql: string; parameters: readonly unknown[] }) => {
          const s = q.sql;
          log.push(s);
          let m: RegExpMatchArray | null;
          if ((m = s.match(/^savepoint (\w+)/))) {
            snaps.push({ name: m[1], m: new Map(milestones), s: new Map(syncCommands) });
            return { rows: [] as never[] };
          }
          if ((m = s.match(/^rollback to savepoint (\w+)/))) {
            const i = snaps.map((x) => x.name).lastIndexOf(m[1]);
            milestones = new Map(snaps[i].m);
            syncCommands = new Map(snaps[i].s);
            return { rows: [] as never[] };
          }
          if (s.startsWith('release savepoint')) {
            snaps.pop();
            return { rows: [] as never[] };
          }
          if (s.startsWith('insert into "onboarding_milestones"')) {
            if (opts.failMilestoneInsert) throw new Error('boom');
            const [tenant, key, at] = q.parameters as [string, string, Date];
            const k = `${tenant}|${key}`;
            if (milestones.has(k)) return { rows: [] as never[] };
            milestones.set(k, at);
            return { rows: [{ key }] as never[] };
          }
          if (s.includes('from "onboarding_milestones"')) {
            const [tenant, key] = q.parameters as [string, string | undefined];
            const rows = [...milestones].filter(([k]) => k.startsWith(`${tenant}|`) && (key === undefined || k.endsWith(`|${key}`))).map(([k, at]) => ({ key: k.split('|')[1], reached_at: at }));
            return { rows: rows as never[] };
          }
          if (s.startsWith('insert into "sync_commands"')) {
            const p = q.parameters as unknown[];
            syncCommands.set(p[1] as string, { payload_hash: p[3] as Buffer, result: JSON.parse(p[7] as string) });
            return { rows: [] as never[] };
          }
          if (s.includes('from "sync_commands"')) {
            const hit = syncCommands.get((q.parameters as string[])[1]);
            return { rows: (hit ? [hit] : []) as never[] };
          }
          return { rows: [] as never[] };
        },
      };
    }
  }
  const db = new Kysely<DB>({
    dialect: { createAdapter: () => new PostgresAdapter(), createDriver: () => new D(), createIntrospector: (d) => new PostgresIntrospector(d), createQueryCompiler: () => new PostgresQueryCompiler() },
  });
  return { trx: db as unknown as Transaction<DB>, has: (key: string) => milestones.has(`${T}|${key}`), at: (key: string) => milestones.get(`${T}|${key}`), log };
}

const counter = (n: () => number) => ({ count: async () => ({ students: n(), assistants: 0 }) });
const actor = { tid: T, sub: 'u1', role: 'owner', perms: [] } as unknown as AccessClaims;

function harness(students = 0, dbOpts: Parameters<typeof fakeDb>[0] = {}) {
  const f = fakeDb(dbOpts);
  const state = { students };
  const svc = new OnboardingService(counter(() => state.students));
  const registry = new CommandRegistry();
  new OnboardingHooks(registry, svc).onModuleInit();
  const ok = async () => ({ entityId: 'e1' });
  for (const type of ['group.create', 'student.create', 'attendance.mark', 'pending_registration.convert', 'student.patch']) {
    registry.register({ type, permission: null, schema: z.object({}).passthrough(), apply: ok });
  }
  const audit = {} as never;
  const commands = new CommandsService({ run: async (_t: string, fn: (t: unknown) => Promise<unknown>) => ({ result: await fn(f.trx), seq: 1 }) } as never, registry, audit);
  const run = async (type: string, id = `c-${type}-${Math.random()}`) => (await commands.apply(actor, [{ commandId: id, type, payload: {}, clientTs: new Date().toISOString() }])).results[0];
  return { f, svc, state, registry, run };
}

describe('OnboardingService.reach', () => {
  it('returns true once and keeps the original reached_at', async () => {
    const { f, svc } = harness();
    const t1 = new Date('2026-01-01T00:00:00Z');
    expect(await svc.reach(f.trx, T, 'group_created', t1)).toBe(true);
    expect(await svc.reach(f.trx, T, 'group_created', new Date('2026-02-02T00:00:00Z'))).toBe(false);
    expect(f.at('group_created')).toEqual(t1);
  });
  it('exposes exactly the six keys', () => {
    expect([...MILESTONE_KEYS]).toEqual(['group_created', 'students_added', 'attendance_taken', 'invoices_issued', 'family_code_shared', 'family_code_redeemed']);
  });
});

describe('milestones as command side effects', () => {
  it('group.create reaches group_created', async () => {
    const h = harness();
    expect((await h.run('group.create')).status).toBe('applied');
    expect(h.f.has('group_created')).toBe(true);
  });
  it('attendance.mark reaches attendance_taken', async () => {
    const h = harness();
    await h.run('attendance.mark');
    expect(h.f.has('attendance_taken')).toBe(true);
  });
  it('4 active students: not reached; the 5th reaches students_added', async () => {
    const h = harness(4);
    await h.run('student.create');
    expect(h.f.has('students_added')).toBe(false);
    h.state.students = 5;
    await h.run('student.create');
    expect(h.f.has('students_added')).toBe(true);
  });
  it.each(['pending_registration.convert', 'student.patch'])('%s also counts toward students_added', async (type) => {
    const h = harness(5);
    await h.run(type);
    expect(h.f.has('students_added')).toBe(true);
  });
  it('a milestone failure never fails the command and writes nothing', async () => {
    const h = harness(0, { failMilestoneInsert: true });
    const r = await h.run('group.create');
    expect(r.status).toBe('applied');
    expect(h.f.has('group_created')).toBe(false);
    expect(h.f.log.some((s) => s.startsWith('rollback to savepoint onboarding_milestone'))).toBe(true);
  });
  it('a command rejected by a later hook writes no milestone (same savepoint)', async () => {
    const h = harness();
    h.registry.afterApply('group.create', async () => {
      throw new CommandRejection('nope', 'later hook rejects');
    });
    const r = await h.run('group.create');
    expect(r.status).toBe('rejected');
    expect(h.f.has('group_created')).toBe(false);
  });
  it('a rejected handler never reaches the hooks', async () => {
    const h = harness();
    const hooks = jest.spyOn(h.registry, 'hooksFor');
    const r = await h.run('does.not.exist');
    expect(r.status).toBe('rejected');
    expect(hooks).not.toHaveBeenCalled();
    expect(h.f.has('group_created')).toBe(false);
  });
  it('replay never re-runs hooks', async () => {
    const h = harness();
    const spy = jest.spyOn(h.registry, 'hooksFor');
    await h.run('group.create', 'same-id');
    expect(spy).toHaveBeenCalledTimes(1);
    const again = await h.run('group.create', 'same-id');
    expect(again.replayed).toBe(true);
    expect(spy).toHaveBeenCalledTimes(1);
  });
});

describe('OnboardingService.checklist', () => {
  it('lists the five items in order, unreached as null', async () => {
    const { f, svc } = harness();
    await svc.reach(f.trx, T, 'attendance_taken', new Date('2026-03-01T10:00:00Z'));
    expect(await svc.checklist(f.trx, T)).toEqual([
      { key: 'group_created', reachedAt: null },
      { key: 'students_added', reachedAt: null },
      { key: 'attendance_taken', reachedAt: '2026-03-01T10:00:00.000Z' },
      { key: 'invoices_issued', reachedAt: null },
      { key: 'family_code_shared', reachedAt: null },
    ]);
  });
  it('a redeemed family code also marks family_code_shared', async () => {
    const { f, svc } = harness();
    await svc.reach(f.trx, T, 'family_code_redeemed', new Date('2026-03-02T10:00:00Z'));
    const items = await svc.checklist(f.trx, T);
    expect(items[4]).toEqual({ key: 'family_code_shared', reachedAt: '2026-03-02T10:00:00.000Z' });
  });
  it('shared wins over redeemed when both exist', async () => {
    const { f, svc } = harness();
    await svc.reach(f.trx, T, 'family_code_shared', new Date('2026-03-01T00:00:00Z'));
    await svc.reach(f.trx, T, 'family_code_redeemed', new Date('2026-03-05T00:00:00Z'));
    expect((await svc.checklist(f.trx, T))[4].reachedAt).toBe('2026-03-01T00:00:00.000Z');
  });
});

describe('direct call sites (wiring)', () => {
  const read = (p: string) => readFileSync(join(__dirname, '..', p), 'utf8');
  it.each([
    ['money/invoice-ledger.service.ts', "'invoices_issued'"],
    ['access-codes/access-codes.service.ts', "'family_code_shared'"],
    ['family/family.service.ts', "'family_code_redeemed'"],
    ['students/students.service.ts', 'studentsChanged'],
  ])('%s calls the onboarding service', (file, needle) => {
    const src = read(file);
    expect(src).toContain('this.onboarding.');
    expect(src).toContain(needle);
  });
  it('access-code show and rotate both mark family_code_shared', () => {
    expect((read('access-codes/access-codes.service.ts').match(/'family_code_shared'/g) ?? []).length).toBe(2);
  });
});
