import { config as loadDotenv } from 'dotenv';
import { Pool } from 'pg';

/** Jest e2e globalTeardown: drops the template and any per-file test database a crashed worker left behind. */
export default async function globalTeardown(): Promise<void> {
  loadDotenv({ quiet: true });
  const baseOwnerUrl = process.env.DATABASE_OWNER_URL;
  if (!baseOwnerUrl) return;
  const admin = new Pool({ connectionString: baseOwnerUrl, max: 1 });
  try {
    const { rows } = await admin.query<{ datname: string }>("select datname from pg_database where datname like 'mudarris\\_test\\_%'");
    for (const { datname } of rows) await admin.query(`drop database if exists "${datname.replace(/"/g, '""')}" with (force)`);
  } finally {
    await admin.end();
  }
}
