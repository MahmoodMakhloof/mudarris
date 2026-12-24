import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { DummyDriver, Kysely, PostgresAdapter, PostgresIntrospector, PostgresQueryCompiler, type DatabaseConnection, type Transaction } from 'kysely';
import { AccessCodesService } from '../access-codes/access-codes.service';
import { encryptCode } from '../access-codes/codes';
import type { AccessClaims } from '../auth/tokens';
import type { DB } from '../db/schema';
import { FamilyService } from '../family/family.service';
import { InvoiceLedger } from '../money/invoice-ledger.service';
import { invoiceId } from '../money/money-ids';
import { StudentsService } from '../students/students.service';
import { OnboardingHooks } from './onboarding.hooks';
import { OnboardingService } from './onboarding.service';
import { CommandRegistry } from '../sync/commands/command.registry';

const T = '11111111-1111-4111-8111-111111111111';
const S = '22222222-2222-4222-8222-222222222222';
const KEY = Buffer.alloc(32, 7).toString('base64');
const ENV = { CODE_PEPPER: 'p'.repeat(20), CODE_ENC_KEY: KEY } as never;

type Row = Record<string, unknown>;
/** Scripted DB: `rows(sql, params)` answers selects; every insert into onboarding_milestones is recorded. */
function scripted(rows: (sql: string, params: readonly unknown[]) => Row[] | undefined = () => undefined) {
  const reached: string[] = [];
  class D extends DummyDriver {
    async acquireConnection(): Promise<DatabaseConnection> {
      return {
        streamQuery: async function* () {},
        executeQuery: async (q: { sql: string; parameters: readonly unknown[] }) => {
          if (q.sql.startsWith('insert into "onboarding_milestones"')) {
            const key = q.parameters[1] as string;
            if (reached.includes(key)) return { rows: [] as never[] };
            reached.push(key);
            return { rows: [{ key }] as never[] };
          }
          return { rows: (rows(q.sql, q.parameters) ?? []) as never[] };
        },
      };
    }
  }
  const db = new Kysely<DB>({
    dialect: { createAdapter: () => new PostgresAdapter(), createDriver: () => new D(), createIntrospector: (d) => new PostgresIntrospector(d), createQueryCompiler: () => new PostgresQueryCompiler() },
  });
  return { db, trx: db as unknown as Transaction<DB>, reached };
}
const onboardingWith = (students = 0) => new OnboardingService({ count: async () => ({ students, assistants: 0 }) });
const audit = { record: async () => undefined, recordMany: async () => undefined } as never;
const user = { tid: T, sub: 'u1' } as unknown as AccessClaims;

describe('InvoiceLedger.ensureInvoice -> invoices_issued', () => {
  const src = {
    src: {
      month: '2026-12',
      student: { joinDate: null, groupId: null, isPrivate: true, customMonthlyFee: '100.00', discountType: 'none', discountValue: '0', discountIsPercent: false },
      group: null,
      profile: { halfMonthThreshold: 16, siblingDiscountPercent: '0' },
      calendarPercent: 100,
    },
    billDay: 1,
  };
  const ledgerFor = (existing: boolean, inserted: boolean) => {
    const h = scripted((sql) => (sql.startsWith('select "id" from "invoices"') ? (existing ? [{ id: 'x' }] : []) : sql.startsWith('insert into "invoices"') ? (inserted ? [{ id: invoiceId(S, '2026-12') }] : []) : []));
    const onboarding = onboardingWith();
    const ledger = new InvoiceLedger(audit, onboarding);
    jest.spyOn(ledger, 'loadPricingSource').mockResolvedValue(src as never);
    return { h, ledger };
  };

  it('a newly created invoice reaches invoices_issued', async () => {
    const { h, ledger } = ledgerFor(false, true);
    expect(await ledger.ensureInvoice(h.trx, T, S, '2026-12', 'job')).toMatchObject({ created: true });
    expect(h.reached).toEqual(['invoices_issued']);
  });
  it('an existing invoice or a lost insert race does not', async () => {
    for (const [existing, inserted] of [[true, false], [false, false]]) {
      const { h, ledger } = ledgerFor(existing, inserted);
      expect(await ledger.ensureInvoice(h.trx, T, S, '2026-12', 'manual')).toMatchObject({ created: false });
      expect(h.reached).toEqual([]);
    }
  });
});

describe('AccessCodesService -> family_code_shared', () => {
  const codeRows = (sql: string): Row[] | undefined => {
    if (sql.includes('from "students"')) return [{ id: S }];
    if (sql.includes('from "access_codes"') && sql.includes('"code_enc"')) return [{ scope: 'parent', code_enc: encryptCode('ABCDEFGHJKMN', KEY) }];
    if (sql.startsWith('insert into "access_codes"')) return [{ id: 'new' }];
    return undefined;
  };
  it('show reaches family_code_shared when codes are returned', async () => {
    const h = scripted(codeRows);
    const svc = new AccessCodesService(h.db, ENV, audit, onboardingWith());
    expect(await svc.show(T, S)).toEqual({ parent: 'ABCD-EFGH-JKMN', student: '' });
    expect(h.reached).toEqual(['family_code_shared']);
  });
  it('show with no active codes does not', async () => {
    const h = scripted((sql) => (sql.includes('from "students"') ? [{ id: S }] : undefined));
    const svc = new AccessCodesService(h.db, ENV, audit, onboardingWith());
    await svc.show(T, S);
    expect(h.reached).toEqual([]);
  });
  it('show for an unknown student is a 404 and writes no milestone', async () => {
    const h = scripted();
    const svc = new AccessCodesService(h.db, ENV, audit, onboardingWith());
    await expect(svc.show(T, S)).rejects.toMatchObject({ status: 404 });
    expect(h.reached).toEqual([]);
  });
  it('rotate reaches family_code_shared', async () => {
    const h = scripted((sql) => (sql.includes('from "students"') ? [{ id: S }] : sql.startsWith('insert into "access_codes"') ? [{ id: 'new' }] : undefined));
    const svc = new AccessCodesService(h.db, ENV, audit, onboardingWith());
    const r = await svc.rotate(user, S, 'parent');
    expect(r.code).toMatch(/^[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}$/);
    expect(h.reached).toEqual(['family_code_shared']);
  });
});

describe('FamilyService.redeem -> family_code_redeemed (implies shared in the checklist)', () => {
  const rows = (sql: string): Row[] | undefined => {
    if (sql.includes('redeem_lookup')) return [{ access_code_id: 'ac1', tenant_id: T, student_id: S, scope: 'parent' }];
    if (sql.includes('from "students"')) return [{ id: S, name: 'Ali' }];
    if (sql.includes('from "tenants"')) return [{ id: T, display_name: 'Mr X' }];
    if (sql.includes('from "onboarding_milestones"')) return [{ key: 'family_code_redeemed', reached_at: new Date('2026-12-04T10:00:00Z') }];
    return undefined;
  };
  it('a valid redeem reaches family_code_redeemed and the checklist then shows shared', async () => {
    const h = scripted(rows);
    const onboarding = onboardingWith();
    const svc = new FamilyService(h.db, ENV, audit, onboarding);
    const out = await svc.redeem('ABCD-EFGH-JKMN', 'phone');
    expect(out.student.name).toBe('Ali');
    expect(h.reached).toEqual(['family_code_redeemed']);
    expect((await onboarding.checklist(h.trx, T))[4]).toEqual({ key: 'family_code_shared', reachedAt: '2026-12-04T10:00:00.000Z' });
  });
  it('an invalid code reaches nothing', async () => {
    const h = scripted();
    const svc = new FamilyService(h.db, ENV, audit, onboardingWith());
    await expect(svc.redeem('ABCD-EFGH-JKMN', null)).rejects.toMatchObject({ status: 404 });
    expect(h.reached).toEqual([]);
  });
});

describe('REST POST /students -> students_added at the 5th active student', () => {
  const make = (activeAfterCreate: number) => {
    const h = scripted();
    const writer = { run: async (_t: string, fn: (trx: unknown) => Promise<unknown>) => ({ result: await fn(h.trx) }) };
    const svc = new StudentsService(h.db, {} as never, writer as never, { assertCanCreate: async () => ({ overLimit: false }) } as never, onboardingWith(activeAfterCreate));
    jest.spyOn(svc, 'createInTrx').mockResolvedValue({ id: S, name: 'n', cardCode: 'c' } as never);
    return { h, svc };
  };
  it('the 4th does not reach it, the 5th does', async () => {
    const a = make(4);
    await a.svc.create(T, 'n');
    expect(a.h.reached).toEqual([]);
    const b = make(5);
    await b.svc.create(T, 'n');
    expect(b.h.reached).toEqual(['students_added']);
  });
});

describe('docs/SYNC_PROTOCOL.md documents every onboarding hook', () => {
  it('has a "Side effect:" line for each type OnboardingHooks hooks (drift guard mirror)', () => {
    const registry = new CommandRegistry();
    new OnboardingHooks(registry, onboardingWith()).onModuleInit();
    const types = registry.hookedTypes();
    expect(types.sort()).toEqual(['attendance.mark', 'group.create', 'pending_registration.convert', 'student.create', 'student.patch']);
    const doc = readFileSync(join(__dirname, '../../../../docs/SYNC_PROTOCOL.md'), 'utf8');
    for (const type of types) {
      const start = doc.indexOf(`### \`${type}\``);
      expect(start).toBeGreaterThan(-1);
      const next = doc.indexOf('\n### ', start + 1);
      expect(/^Side effect: /m.test(doc.slice(start, next === -1 ? undefined : next))).toBe(true);
    }
  });
});
