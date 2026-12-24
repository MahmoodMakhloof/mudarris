import { randomBytes } from 'node:crypto';
import { config as loadDotenv } from 'dotenv';
import { Pool } from 'pg';
import { migrate } from '../../src/db/migrate';
import { TEMPLATE_DB, TEST_POOL_MAX, testAppPassword, withDb } from './db-names';

loadDotenv({ quiet: true });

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

const pgCode = (err: unknown): string | undefined => (err as { code?: string }).code;

/**
 * Creates a fresh, fully migrated database for this spec file: a copy of the template the
 * jest globalSetup migrated (test/support/global-setup.ts). Without a template (a spec run
 * outside the e2e config) it falls back to migrating the new database itself.
 */
export async function createTestDb(): Promise<TestDb> {
  const baseOwnerUrl = process.env.DATABASE_OWNER_URL;
  if (!baseOwnerUrl) throw new Error('DATABASE_OWNER_URL is required for DB tests');
  const name = `mudarris_test_${process.pid}_${randomBytes(3).toString('hex')}`;

  const admin = new Pool({ connectionString: baseOwnerUrl, max: 1 });
  let fromTemplate = true;
  try {
    for (let attempt = 0; ; attempt++) {
      try {
        await admin.query(`create database ${name} template ${TEMPLATE_DB}`);
        break;
      } catch (err) {
        if (pgCode(err) === '3D000') {
          // No template (globalSetup did not run): plain database, migrated below.
          await admin.query(`create database ${name}`);
          fromTemplate = false;
          break;
        }
        // 55006: the template is momentarily in use (another worker's copy is connecting); retry.
        if (attempt >= 20 || pgCode(err) !== '55006') throw err;
        await new Promise((r) => setTimeout(r, 100 * (attempt + 1)));
      }
    }
  } finally {
    await admin.end();
  }

  const ownerUrl = withDb(baseOwnerUrl, name);
  if (!fromTemplate) await migrate(ownerUrl, testAppPassword());
  const appUrl = withDb(baseOwnerUrl, name, 'mudarris_app', testAppPassword());
  const owner = new Pool({ connectionString: ownerUrl, max: TEST_POOL_MAX });
  const app = new Pool({ connectionString: appUrl, max: TEST_POOL_MAX });
  // The forced drop below ends whatever is still open; a late word of it is not the next spec's failure.
  for (const pool of [owner, app]) pool.on('error', () => undefined);

  return {
    owner,
    app,
    ownerUrl,
    appUrl,
    /** Empties every table except schema_migrations and what the migrations put in: plans, the trial, the consent text. */
    async truncate() {
      const { rows } = await owner.query<{ t: string }>(
        `select format('%I.%I', schemaname, tablename) as t from pg_tables
         where schemaname = 'public' and tablename not in ('schema_migrations', 'plans', 'billing_settings', 'consent_texts', 'consent_settings', 'contact_settings')`,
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
