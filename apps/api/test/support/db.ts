import { randomBytes } from 'node:crypto';
import { config as loadDotenv } from 'dotenv';
import { Pool } from 'pg';
import { migrate } from '../../src/db/migrate';

loadDotenv({ quiet: true });

// The role is cluster-wide, so tests must reuse the dev/CI password rather than clobber it.
const TEST_APP_PASSWORD = process.env.MUDARRIS_APP_PASSWORD ?? 'mudarris_app_test';

export interface TestDb {
  /** Superuser/owner connection: sees across tenants, bypasses RLS. */
  owner: Pool;
  /** mudarris_app connection: what the API uses; subject to RLS. */
  app: Pool;
  ownerUrl: string;
  appUrl: string;
  truncate(): Promise<void>;
  destroy(): Promise<void>;
}

function withDb(url: string, db: string, user?: string, password?: string): string {
  const u = new URL(url);
  u.pathname = `/${db}`;
  if (user) u.username = user;
  if (password) u.password = password;
  return u.toString();
}

/** Creates a fresh, fully migrated database for this Jest worker. */
export async function createTestDb(): Promise<TestDb> {
  const baseOwnerUrl = process.env.DATABASE_OWNER_URL;
  if (!baseOwnerUrl) throw new Error('DATABASE_OWNER_URL is required for DB tests');
  const name = `mudarris_test_${process.pid}_${randomBytes(3).toString('hex')}`;

  const admin = new Pool({ connectionString: baseOwnerUrl, max: 1 });
  await admin.query(`create database ${name}`);
  await admin.end();

  const ownerUrl = withDb(baseOwnerUrl, name);
  await migrate(ownerUrl, TEST_APP_PASSWORD);
  const appUrl = withDb(baseOwnerUrl, name, 'mudarris_app', TEST_APP_PASSWORD);
  const owner = new Pool({ connectionString: ownerUrl });
  const app = new Pool({ connectionString: appUrl });

  return {
    owner,
    app,
    ownerUrl,
    appUrl,
    async truncate() {
      const { rows } = await owner.query<{ t: string }>(
        `select format('%I.%I', schemaname, tablename) as t from pg_tables
         where schemaname = 'public' and tablename <> 'schema_migrations'`,
      );
      if (rows.length === 0) return;
      await owner.query(`truncate ${rows.map((r) => r.t).join(', ')} restart identity cascade`);
    },
    /** Always drops the database, even if closing a pool fails; call after app.close(). */
    async destroy() {
      await Promise.allSettled([app.end(), owner.end()]);
      const a = new Pool({ connectionString: baseOwnerUrl, max: 1 });
      try {
        await a.query(`drop database if exists ${name} with (force)`);
      } finally {
        await a.end();
      }
    },
  };
}
