import { Kysely, PostgresDialect, sql } from 'kysely';
import { Pool } from 'pg';
import { randomUUID } from 'node:crypto';
import type { DB } from '../../src/db/schema';
import { withTenant } from '../../src/tenancy/with-tenant';
import { createTestDb, TestDb } from '../support/db';

describe('tenant table helpers', () => {
  let tdb: TestDb;
  let db: Kysely<DB>;

  beforeAll(async () => {
    tdb = await createTestDb();
    db = new Kysely<DB>({ dialect: new PostgresDialect({ pool: new Pool({ connectionString: tdb.appUrl }) }) });
  }, 120_000);
  afterAll(async () => {
    await db?.destroy();
    await tdb?.destroy();
  }, 120_000);

  it('enable_tenant_rls enables + forces RLS and creates the tenant_isolation policy', async () => {
    await tdb.owner.query('create table scratch_t(id uuid primary key, tenant_id uuid not null)');
    await tdb.owner.query(`select enable_tenant_rls('scratch_t')`);
    const c = await tdb.owner.query(`select relrowsecurity, relforcerowsecurity from pg_class where oid = 'scratch_t'::regclass`);
    expect(c.rows[0]).toEqual({ relrowsecurity: true, relforcerowsecurity: true });
    const p = await tdb.owner.query(`select qual, with_check from pg_policies where tablename='scratch_t' and policyname='tenant_isolation'`);
    expect(p.rows).toHaveLength(1);
    expect(p.rows[0].qual).toContain('app.tenant_id');
    expect(p.rows[0].with_check).toContain('app.tenant_id');
  });

  it('enable_tenant_rls is not executable by mudarris_app', async () => {
    const r = await tdb.owner.query(`select has_function_privilege('mudarris_app','enable_tenant_rls(regclass)','EXECUTE') as ok`);
    expect(r.rows[0].ok).toBe(false);
  });

  it('touch_updated_at only bumps updated_at when the row really changed', async () => {
    await tdb.owner.query('create table scratch2(id int primary key, v int not null, updated_at timestamptz not null default now())');
    await tdb.owner.query(
      'create trigger touch before update on scratch2 for each row execute function public.touch_updated_at()',
    );
    await tdb.owner.query(`insert into scratch2 values (1, 1, '2000-01-01')`);
    await tdb.owner.query('update scratch2 set v = v');
    const same = await tdb.owner.query(`select updated_at = '2000-01-01' as unchanged from scratch2`);
    expect(same.rows[0].unchanged).toBe(true);
    await tdb.owner.query('update scratch2 set v = v + 1');
    const changed = await tdb.owner.query(`select updated_at > '2000-01-01' as bumped from scratch2`);
    expect(changed.rows[0].bumped).toBe(true);
  });

  it('withTenant accepts an isolation option and stays backward compatible', async () => {
    const t = randomUUID();
    const rr = await withTenant(
      db,
      t,
      async (trx) => (await sql<{ transaction_isolation: string }>`show transaction_isolation`.execute(trx)).rows[0].transaction_isolation,
      { isolation: 'repeatable read' },
    );
    expect(rr).toBe('repeatable read');
    const rc = await withTenant(db, t, async (trx) => (await sql<{ transaction_isolation: string }>`show transaction_isolation`.execute(trx)).rows[0].transaction_isolation);
    expect(rc).toBe('read committed');
  });

  it('truncate() empties every public table except schema_migrations', async () => {
    await tdb.owner.query('create table not_in_old_list(id int)');
    await tdb.owner.query('insert into not_in_old_list values (1)');
    await tdb.truncate();
    expect((await tdb.owner.query('select count(*)::int as n from not_in_old_list')).rows[0].n).toBe(0);
    expect((await tdb.owner.query('select count(*)::int as n from schema_migrations')).rows[0].n).toBeGreaterThan(0);
  });
});
