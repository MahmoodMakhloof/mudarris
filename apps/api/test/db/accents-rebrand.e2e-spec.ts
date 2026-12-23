import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { createTestDb, TestDb } from '../support/db';

/** 0039 on a database that still holds the accents from before the rebrand, one teacher per name. */
describe('migration 0039 (teacher accents)', () => {
  let tdb: TestDb;
  beforeAll(async () => {
    tdb = await createTestDb();
  });
  afterAll(async () => {
    await tdb.destroy();
  });

  it('moves every stored accent to its new name and refuses the old names', async () => {
    const want: Record<string, string> = {
      champagne: 'green', sapphire: 'blue', emerald: 'green', ruby: 'pink',
      amethyst: 'violet', teal: 'cyan', copper: 'orange', graphite: 'slate',
    };
    const ids: Record<string, string> = {};
    const db = tdb.owner;
    await db.query('ALTER TABLE teacher_profiles DROP CONSTRAINT teacher_profiles_accent_check');
    for (const old of Object.keys(want)) {
      const id = (ids[old] = randomUUID());
      await db.query('insert into tenants (id, slug, display_name) values ($1, $2, $3)', [id, `t-${old}`, old]);
      await db.query('insert into teacher_profiles (tenant_id, display_name, accent) values ($1, $2, $2)', [id, old]);
    }
    await db.query("ALTER TABLE teacher_profiles ADD CONSTRAINT teacher_profiles_accent_check CHECK (accent <> '')");
    await db.query(readFileSync(join(__dirname, '../../migrations/0039_teacher_accents_rebrand.sql'), 'utf8'));
    for (const [old, now] of Object.entries(want)) {
      const r = await db.query('select accent from teacher_profiles where tenant_id = $1', [ids[old]]);
      expect([old, r.rows[0].accent]).toEqual([old, now]);
      await expect(db.query('update teacher_profiles set accent = $2 where tenant_id = $1', [ids[old], old])).rejects.toThrow();
    }
  });
});
