import { config as loadDotenv } from 'dotenv';
import { Pool } from 'pg';
import { migrate } from '../../src/db/migrate';
import { TEMPLATE_DB, testAppPassword, withDb } from './db-names';

/**
 * Jest e2e globalSetup: migrates ONE template database (and sets the mudarris_app role
 * password once, the role being cluster-wide). Every spec file then copies it with
 * `CREATE DATABASE … TEMPLATE mudarris_test_template` (test/support/db.ts), which is much
 * faster than migrating per file and keeps parallel workers off the role catalog row.
 */
export default async function globalSetup(): Promise<void> {
  loadDotenv({ quiet: true });
  const baseOwnerUrl = process.env.DATABASE_OWNER_URL;
  if (!baseOwnerUrl) throw new Error('DATABASE_OWNER_URL is required for DB tests');

  const admin = new Pool({ connectionString: baseOwnerUrl, max: 1 });
  try {
    await admin.query(`drop database if exists ${TEMPLATE_DB} with (force)`);
    await admin.query(`create database ${TEMPLATE_DB}`);
  } finally {
    await admin.end();
  }
  // migrate() closes its own connection: CREATE DATABASE … TEMPLATE needs the template idle.
  await migrate(withDb(baseOwnerUrl, TEMPLATE_DB), testAppPassword());
}
