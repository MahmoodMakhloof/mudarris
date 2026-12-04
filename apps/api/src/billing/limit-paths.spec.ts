import { DummyDriver, Kysely, PostgresAdapter, PostgresIntrospector, PostgresQueryCompiler, type DatabaseConnection, type Transaction } from 'kysely';
import type { AccessClaims } from '../auth/tokens';
import type { DB } from '../db/schema';
import { StaffService } from '../staff/staff.service';
import { StudentCommands } from '../students/student.commands';
import { StudentsService } from '../students/students.service';
import { CommandRejection } from '../sync/commands/command.types';
import { toRejection } from '../sync/commands/rejections';
import { PlanLimitError, type PlanLimitsService } from './plan-limits.service';
import type { StudentLimitGuard } from './student-limit.guard';

const T = '11111111-1111-4111-8111-111111111111';

function fakeDb(rows: unknown[] = []) {
  const sqls: string[] = [];
  class D extends DummyDriver {
    async acquireConnection(): Promise<DatabaseConnection> {
      return { executeQuery: async (q: { sql: string }) => (sqls.push(q.sql), { rows } as never), streamQuery: async function* () {} };
    }
  }
  const db = new Kysely<DB>({
    dialect: { createAdapter: () => new PostgresAdapter(), createDriver: () => new D(), createIntrospector: (d) => new PostgresIntrospector(d), createQueryCompiler: () => new PostgresQueryCompiler() },
  });
  return { db, trx: db as unknown as Transaction<DB>, sqls };
}
const limitErr = new PlanLimitError('plan_limit_reached', 'student', 120, 120);

describe('CommandRejection details', () => {
  it('is backward compatible and serialises through toRejection', () => {
    expect(toRejection(new CommandRejection('x', 'm'))).toEqual({ code: 'x', message: 'm' });
    const r = toRejection(limitErr.toRejection());
    expect(r).toEqual({ code: 'plan_limit_reached', message: limitErr.message, details: { resource: 'student', limit: 120, used: 120 } });
    // The stored/returned result is JSON of { commandId, status, ...rejection }.
    expect(JSON.parse(JSON.stringify({ status: 'rejected', ...r }))).toMatchObject({ details: { limit: 120, used: 120 } });
  });
});

describe('REST POST /students (StudentsService.create)', () => {
  function svc(assert: PlanLimitsService['assertCanCreate']) {
    const writer = { run: async (_t: string, fn: (trx: unknown) => Promise<unknown>) => ({ result: await fn({}) }) };
    const s = new StudentsService({} as never, {} as never, writer as never, { assertCanCreate: assert } as never, { studentsChanged: async () => {} } as never);
    const create = jest.spyOn(s, 'createInTrx').mockResolvedValue({ id: 'i', name: 'n', cardCode: 'c' } as never);
    return { s, create };
  }
  it('refuses online over the limit with the structured 403 and creates nothing', async () => {
    const { s, create } = svc(async () => {
      throw limitErr;
    });
    const e = (await s.create(T, 'x').catch((x: unknown) => x)) as { getStatus(): number; getResponse(): object };
    expect(e.getStatus()).toBe(403);
    expect(e.getResponse()).toMatchObject({ code: 'plan_limit_reached', details: { limit: 120, used: 120 } });
    expect(create).not.toHaveBeenCalled();
  });
  it('creates when allowed (never passes offline)', async () => {
    const seen: unknown[] = [];
    const { s, create } = svc(async (_a, _b, _c, o) => (seen.push(o), { overLimit: false }));
    await expect(s.create(T, 'x')).resolves.toMatchObject({ id: 'i' });
    expect(seen).toEqual([undefined]);
    expect(create).toHaveBeenCalled();
  });
});

describe('student.patch status -> active', () => {
  function setup(curRow: object | undefined, check: StudentLimitGuard['check']) {
    let handler: { apply: (ctx: unknown, p: unknown) => Promise<unknown> } | undefined;
    const registry = { register: (h: { type: string; apply: never }) => h.type === 'student.patch' && (handler = h) };
    const students = { patch: jest.fn(async () => ({ id: 's1' })) };
    const flag = jest.fn(async () => undefined);
    const guard = { check: jest.fn(check), flag } as unknown as StudentLimitGuard;
    new StudentCommands(registry as never, students as never, guard).onModuleInit();
    const { trx } = fakeDb(curRow ? [curRow] : []);
    return { run: (fields: object) => handler!.apply({ trx, tenantId: T, clientTs: new Date() }, { id: 's1', fields }), students, guard, flag };
  }
  it('inactive -> active takes a seat: checked, refused with details when full, flagged when offline-over', async () => {
    const full = setup({ status: 'inactive', deleted_at: null }, async () => {
      throw limitErr.toRejection();
    });
    const e = (await full.run({ status: 'active' }).catch((x: unknown) => x)) as CommandRejection;
    expect(e.code).toBe('plan_limit_reached');
    expect(e.details).toEqual({ resource: 'student', limit: 120, used: 120 });
    expect(full.students.patch).not.toHaveBeenCalled();

    const off = setup({ status: 'suspended', deleted_at: null }, async () => ({ overLimit: true }));
    await off.run({ status: 'active' });
    expect(off.guard.check).toHaveBeenCalledTimes(1);
    expect(off.flag).toHaveBeenCalledWith(expect.anything(), 's1', true);
  });
  it('no seat check when already active, deactivating, or not touching status', async () => {
    const a = setup({ status: 'active', deleted_at: null }, async () => ({ overLimit: false }));
    await a.run({ status: 'active' });
    const b = setup({ status: 'active', deleted_at: null }, async () => ({ overLimit: false }));
    await b.run({ status: 'inactive' });
    await b.run({ name: 'n' });
    expect(a.guard.check).not.toHaveBeenCalled();
    expect(b.guard.check).not.toHaveBeenCalled();
  });
});

describe('staff.update seat accounting', () => {
  const actor = { sub: 'owner-id', tid: T, role: 'owner', perms: [] } as unknown as AccessClaims;
  const member = (status: string) => ({ id: 'u1', email: 'e', display_name: 'd', role: 'assistant', permissions: [], status });
  function svc(status: string, assert: PlanLimitsService['assertCanCreate']) {
    const { db } = fakeDb([member(status)]);
    const calls: unknown[][] = [];
    const s = new StaffService(db, { record: async () => undefined } as never, { assertCanCreate: async (...a: Parameters<PlanLimitsService['assertCanCreate']>) => (calls.push(a.slice(2)), assert(...a)) } as never);
    return { s, calls };
  }
  it('re-enabling a disabled member is gated like an assistant create (structured 403)', async () => {
    const { s, calls } = svc('disabled', async () => {
      throw new PlanLimitError('plan_limit_reached', 'assistant', 1, 1);
    });
    const e = (await s.update(actor, 'u1', { status: 'active' }).catch((x: unknown) => x)) as { getStatus(): number; getResponse(): object };
    expect(e.getStatus()).toBe(403);
    expect(e.getResponse()).toMatchObject({ code: 'plan_limit_reached', details: { resource: 'assistant', limit: 1, used: 1 } });
    expect(calls[0]).toEqual(['assistant']);
  });
  it('allowed re-enable succeeds', async () => {
    const { s } = svc('disabled', async () => ({ overLimit: false }));
    await expect(s.update(actor, 'u1', { status: 'active' })).resolves.toMatchObject({ status: 'active' });
  });
  it('active member role/permission edits and disabling are never gated', async () => {
    const act = svc('active', async () => {
      throw new Error('must not be called');
    });
    await expect(act.s.update(actor, 'u1', { role: 'cashier' })).resolves.toMatchObject({ role: 'cashier' });
    await expect(act.s.update(actor, 'u1', { status: 'disabled' })).resolves.toMatchObject({ status: 'disabled' });
    expect(act.calls).toHaveLength(0);
  });
});

describe('student.create wiring', () => {
  function setup(check: StudentLimitGuard['check']) {
    let handler: { apply: (ctx: unknown, p: unknown) => Promise<unknown> } | undefined;
    const registry = { register: (h: { type: string; apply: never }) => h.type === 'student.create' && (handler = h) };
    const students = { createInTrx: jest.fn(async () => ({ id: 's1', cardCode: 'ABCDEFGH' })) };
    const flag = jest.fn(async () => undefined);
    const guard = { check: jest.fn(check), flag } as unknown as StudentLimitGuard;
    new StudentCommands(registry as never, students as never, guard).onModuleInit();
    const { trx } = fakeDb([]);
    return { run: () => handler!.apply({ trx, tenantId: T, clientTs: new Date() }, { id: 's1', cardCode: 'ABCDEFGH', name: 'n' }), students, guard, flag };
  }
  it('checks before creating and flags with the check result', async () => {
    const s = setup(async () => ({ overLimit: true }));
    await s.run();
    expect(s.guard.check).toHaveBeenCalledTimes(1);
    expect(s.students.createInTrx).toHaveBeenCalledTimes(1);
    expect(s.flag).toHaveBeenCalledWith(expect.anything(), 's1', true);
  });
  it('a refused check creates nothing', async () => {
    const s = setup(async () => {
      throw limitErr.toRejection();
    });
    await expect(s.run()).rejects.toMatchObject({ code: 'plan_limit_reached' });
    expect(s.students.createInTrx).not.toHaveBeenCalled();
    expect(s.flag).not.toHaveBeenCalled();
  });
});
