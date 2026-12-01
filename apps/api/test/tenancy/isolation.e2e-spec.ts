import { randomUUID } from 'node:crypto';
import { Kysely } from 'kysely';
import { createKysely } from '../../src/db/kysely';
import type { DB } from '../../src/db/schema';
import { withTenant } from '../../src/tenancy/with-tenant';
import { createTestDb, TestDb } from '../support/db';

describe('tenant isolation via withTenant', () => {
  let tdb: TestDb;
  let db: Kysely<DB>;
  let a: string;
  let b: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    db = createKysely(tdb.appUrl);
  }, 120_000);
  afterAll(async () => {
    await db?.destroy();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    [a, b] = [randomUUID(), randomUUID()];
    await tdb.owner.query('insert into tenants(id, display_name) values ($1,$2),($3,$4)', [a, 'A', b, 'B']);
  });

  async function student(tenant: string, name: string): Promise<string> {
    const id = randomUUID();
    await tdb.owner.query('insert into students(id, tenant_id, name, card_code) values ($1,$2,$3,$4)', [
      id,
      tenant,
      name,
      name,
    ]);
    return id;
  }

  it('rows of tenant B are invisible inside withTenant(A)', async () => {
    await student(a, 'sa');
    await student(b, 'sb');
    const rows = await withTenant(db, a, (trx) => trx.selectFrom('students').selectAll().execute());
    expect(rows.map((r) => r.name)).toEqual(['sa']);
  });

  it('query outside withTenant sees nothing', async () => {
    await student(a, 'sa');
    expect(await db.selectFrom('students').selectAll().execute()).toEqual([]);
  });

  it('context does not leak between transactions on a pooled connection', async () => {
    await student(a, 'sa');
    await withTenant(db, a, (trx) => trx.selectFrom('students').selectAll().execute());
    expect(await db.selectFrom('students').selectAll().execute()).toEqual([]);
  });

  it('insert with foreign tenant_id is rejected', async () => {
    await expect(
      withTenant(db, a, (trx) =>
        trx
          .insertInto('students')
          .values({ id: randomUUID(), tenant_id: b, name: 'x', card_code: 'x' })
          .execute(),
      ),
    ).rejects.toThrow(/row-level security/);
  });

  it('access code for another tenant\'s student fails the composite FK', async () => {
    const sb = await student(b, 'sb');
    await expect(
      withTenant(db, a, (trx) =>
        trx
          .insertInto('access_codes')
          .values({
            id: randomUUID(),
            tenant_id: a,
            student_id: sb,
            scope: 'parent',
            code_hmac: Buffer.from('h'),
            code_enc: Buffer.from('e'),
          })
          .execute(),
      ),
    ).rejects.toThrow(/foreign key/);
  });

  it('family device cannot reference another tenant\'s access code', async () => {
    const sb = await student(b, 'sb');
    const codeB = randomUUID();
    await tdb.owner.query(
      "insert into access_codes(id, tenant_id, student_id, scope, code_hmac, code_enc) values ($1,$2,$3,'parent','\\x01','\\x02')",
      [codeB, b, sb],
    );
    await expect(
      tdb.owner.query(
        "insert into family_devices(id, tenant_id, access_code_id, token_hash) values ($1,$2,$3,'\\x03')",
        [randomUUID(), a, codeB],
      ),
    ).rejects.toThrow(/foreign key/);
  });
});

describe('withTenant input validation', () => {
  it('rejects a non-uuid tenant id up front', async () => {
    await expect(withTenant(null as never, 'not-a-uuid', async () => 1)).rejects.toThrow(/must be a uuid/);
  });
});
