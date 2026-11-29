import { randomUUID } from 'node:crypto';
import { createTestDb, TestDb } from '../support/db';

const RLS_TABLES = ['memberships', 'students', 'access_codes', 'family_devices', 'audit_log'];

describe('migrations', () => {
  let db: TestDb;

  beforeAll(async () => {
    db = await createTestDb();
  });
  afterAll(async () => {
    await db?.destroy();
  });
  beforeEach(async () => {
    await db.truncate();
  });

  it('creates mudarris_app as a non-superuser that cannot bypass RLS', async () => {
    const { rows } = await db.owner.query(
      "select rolbypassrls, rolsuper from pg_roles where rolname = 'mudarris_app'",
    );
    expect(rows).toEqual([{ rolbypassrls: false, rolsuper: false }]);
  });

  it('enables and forces RLS on every tenant-scoped table', async () => {
    const { rows } = await db.owner.query(
      'select relname, relrowsecurity, relforcerowsecurity from pg_class where relname = any($1) order by relname',
      [RLS_TABLES],
    );
    expect(rows.map((r) => r.relname)).toEqual([...RLS_TABLES].sort());
    for (const r of rows) {
      expect(r.relrowsecurity).toBe(true);
      expect(r.relforcerowsecurity).toBe(true);
    }
  });

  it('isolates tenants for the app role', async () => {
    const [a, b] = [randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1,$2),($3,$4)', [a, 'A', b, 'B']);
    await db.owner.query(
      "insert into students(id, tenant_id, name, card_code) values ($1,$2,'sa','c1'),($3,$4,'sb','c1')",
      [randomUUID(), a, randomUUID(), b],
    );

    // no tenant context -> sees nothing
    expect((await db.app.query('select * from students')).rows).toHaveLength(0);

    const client = await db.app.connect();
    try {
      await client.query('begin');
      await client.query("select set_config('app.tenant_id', $1, true)", [a]);
      const seen = await client.query('select name from students');
      expect(seen.rows).toEqual([{ name: 'sa' }]);
      await expect(
        client.query("insert into students(id, tenant_id, name, card_code) values ($1,$2,'x','c2')", [
          randomUUID(),
          b,
        ]),
      ).rejects.toThrow(/row-level security/);
      await client.query('rollback');
    } finally {
      client.release();
    }
  });

  it('memberships: one tenant per user, status limited to active/disabled', async () => {
    const [a, b, u] = [randomUUID(), randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1,$2),($3,$4)', [a, 'A', b, 'B']);
    await db.owner.query("insert into staff_users(id, email, password_hash, display_name) values ($1,'u@x.com','h','U')", [u]);
    await db.owner.query("insert into memberships(id, tenant_id, user_id, role) values ($1,$2,$3,'owner')", [randomUUID(), a, u]);
    await expect(
      db.owner.query("insert into memberships(id, tenant_id, user_id, role) values ($1,$2,$3,'cashier')", [randomUUID(), b, u]),
    ).rejects.toThrow(/memberships_user_id_key/);
    await expect(db.owner.query("update memberships set status = 'banned' where user_id = $1", [u])).rejects.toThrow(
      /memberships_status_check/,
    );
  });

  it('lets audit_log take tenant-less inserts but never reads them back', async () => {
    await db.app.query(
      "insert into audit_log(id, actor_type, action, entity) values ($1,'anonymous','login.failed','user')",
      [randomUUID()],
    );
    expect((await db.app.query('select * from audit_log')).rows).toHaveLength(0);
    expect((await db.owner.query('select * from audit_log')).rows).toHaveLength(1);
  });
});
