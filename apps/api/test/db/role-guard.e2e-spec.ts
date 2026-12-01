import { createKysely } from '../../src/db/kysely';
import { assertSafeDbRole } from '../../src/db/assert-role';
import { createTestDb, TestDb } from '../support/db';

describe('startup DB role assertion', () => {
  let tdb: TestDb;
  beforeAll(async () => {
    tdb = await createTestDb();
  }, 120_000);
  afterAll(async () => {
    await tdb?.destroy();
  }, 120_000);

  it('accepts the mudarris_app role', async () => {
    const db = createKysely(tdb.appUrl);
    try {
      await expect(assertSafeDbRole(db, {})).resolves.toBeUndefined();
    } finally {
      await db.destroy();
    }
  });

  it('refuses a superuser / BYPASSRLS connection', async () => {
    const db = createKysely(tdb.ownerUrl);
    try {
      await expect(assertSafeDbRole(db, {})).rejects.toThrow(/superuser|BYPASSRLS/);
      await expect(assertSafeDbRole(db, { ALLOW_PRIVILEGED_DB: '1' })).rejects.toThrow();
      await expect(
        assertSafeDbRole(db, { NODE_ENV: 'test', ALLOW_PRIVILEGED_DB: '1' }),
      ).resolves.toBeUndefined();
    } finally {
      await db.destroy();
    }
  });
});

describe('app role grant surface', () => {
  let tdb: TestDb;
  beforeAll(async () => {
    tdb = await createTestDb();
  }, 120_000);
  afterAll(async () => {
    await tdb?.destroy();
  }, 120_000);

  it('cannot read schema_migrations', async () => {
    const { rows } = await tdb.owner.query("select has_table_privilege('mudarris_app','schema_migrations','SELECT') as p");
    expect(rows[0].p).toBe(false);
  });

  it('has no TRUNCATE on any table in public', async () => {
    const { rows } = await tdb.owner.query(
      "select c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and has_table_privilege('mudarris_app', c.oid, 'TRUNCATE')",
    );
    expect(rows).toEqual([]);
  });

  it('owns no tables in public', async () => {
    const { rows } = await tdb.owner.query(
      "select tablename from pg_tables where schemaname='public' and tableowner='mudarris_app'",
    );
    expect(rows).toEqual([]);
  });
});
