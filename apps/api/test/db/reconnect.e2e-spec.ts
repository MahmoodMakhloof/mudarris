import { Logger } from '@nestjs/common';
import { sql } from 'kysely';
import { createKysely } from '../../src/db/kysely';
import { createTestDb, TestDb } from '../support/db';

/** The database restarts under a running API (an update, a crash): it goes on by itself, and nothing ends the process. */
describe('a database that goes away for a moment', () => {
  let tdb: TestDb;
  beforeAll(async () => {
    tdb = await createTestDb();
  }, 120_000);
  afterAll(async () => {
    await tdb?.destroy();
  }, 120_000);
  afterEach(() => jest.restoreAllMocks());

  it('a waiting connection that is cut is logged and replaced by the next query', async () => {
    const warned = new Promise<string>((said) => jest.spyOn(Logger.prototype, 'warn').mockImplementation((m) => said(String(m))));
    const db = createKysely(tdb.appUrl, 1);
    const pid = async () => (await sql<{ pid: number }>`select pg_backend_pid() as pid`.execute(db)).rows[0].pid;
    try {
      const first = await pid();
      await tdb.owner.query('select pg_terminate_backend($1)', [first]);
      expect(await warned).toMatch(/connection broke/);
      expect(await pid()).not.toBe(first);
    } finally {
      await db.destroy();
    }
  });
});
