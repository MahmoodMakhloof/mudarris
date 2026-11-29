import 'reflect-metadata';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Client } from 'pg';
import { loadMigrateEnv } from '../config/env';

const MIGRATIONS_DIR = join(__dirname, '..', '..', 'migrations');

/** Applies pending migrations/*.sql in filename order as the owner role; returns applied names. */
export async function migrate(ownerUrl: string, appPassword?: string): Promise<string[]> {
  const client = new Client({ connectionString: ownerUrl });
  await client.connect();
  const applied: string[] = [];
  try {
    await client.query('select pg_advisory_lock(727001)');
    await client.query(
      'create table if not exists schema_migrations (name text primary key, applied_at timestamptz not null default now())',
    );
    const done = new Set(
      (await client.query<{ name: string }>('select name from schema_migrations')).rows.map((r) => r.name),
    );
    const files = readdirSync(MIGRATIONS_DIR)
      .filter((f) => f.endsWith('.sql'))
      .sort();
    for (const file of files) {
      if (done.has(file)) continue;
      await client.query('begin');
      try {
        await client.query(readFileSync(join(MIGRATIONS_DIR, file), 'utf8'));
        await client.query('insert into schema_migrations(name) values ($1)', [file]);
        await client.query('commit');
      } catch (err) {
        await client.query('rollback');
        throw new Error(`Migration ${file} failed: ${(err as Error).message}`, { cause: err });
      }
      applied.push(file);
    }
    if (appPassword) {
      // DDL cannot be parameterised; escape as a literal.
      const literal = `'${appPassword.replace(/'/g, "''")}'`;
      // Roles are cluster-wide; concurrent migrators (parallel test DBs) can collide on the catalog row.
      for (let attempt = 0; ; attempt++) {
        try {
          await client.query(`alter role mudarris_app password ${literal}`);
          break;
        } catch (err) {
          if (attempt >= 5 || !/tuple concurrently updated/.test((err as Error).message)) throw err;
          await new Promise((r) => setTimeout(r, 50 * (attempt + 1)));
        }
      }
    }
    await client.query('select pg_advisory_unlock(727001)');
  } finally {
    await client.end();
  }
  return applied;
}

if (require.main === module) {
  const env = loadMigrateEnv();
  migrate(env.DATABASE_OWNER_URL, env.MUDARRIS_APP_PASSWORD)
    .then((applied) => {
      console.log(applied.length ? `applied: ${applied.join(', ')}` : 'no pending migrations');
    })
    .catch((err) => {
      console.error(err);
      process.exit(1);
    });
}
