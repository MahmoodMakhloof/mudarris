import { randomUUID } from 'node:crypto';
import { Logger } from '@nestjs/common';
import { Kysely, PostgresDialect, sql } from 'kysely';
import { Pool, PoolClient } from 'pg';
import type { DB } from '../../src/db/schema';
import { SyncWriter } from '../../src/sync/sync-writer';
import type { SyncNotifier } from '../../src/sync/sync-notifier';
import { createTestDb, TestDb } from '../support/db';

interface Change {
  seq: number;
  entity: string;
  entity_id: string;
  op: string;
}

describe('change feed core (DB level)', () => {
  let tdb: TestDb;
  let db: Kysely<DB>;
  let A: string;
  let B: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    db = new Kysely<DB>({ dialect: new PostgresDialect({ pool: new Pool({ connectionString: tdb.appUrl }) }) });
  }, 120_000);
  afterAll(async () => {
    await db?.destroy();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    [A, B] = [randomUUID(), randomUUID()];
    await tdb.owner.query('insert into tenants(id, display_name) values ($1,$2),($3,$4)', [A, 'A', B, 'B']);
  });

  /** An app-role connection in an open transaction scoped to `tenant`. */
  async function tenantClient(tenant: string): Promise<PoolClient> {
    const c = await tdb.app.connect();
    await c.query('begin');
    await c.query("select set_config('app.tenant_id', $1, true)", [tenant]);
    return c;
  }

  /** Runs one statement as the app role in its own tenant-scoped transaction. */
  async function asTenant<R extends object = Record<string, unknown>>(tenant: string, text: string, params: unknown[] = []) {
    const c = await tenantClient(tenant);
    try {
      const r = await c.query<R>(text, params);
      await c.query('commit');
      return r.rows;
    } catch (err) {
      await c.query('rollback');
      throw err;
    } finally {
      c.release();
    }
  }

  async function changes(tenant: string): Promise<Change[]> {
    const rows = await asTenant<Change>(tenant, 'select seq, entity, entity_id, op from sync_changes order by seq');
    return rows.map((r) => ({ ...r, seq: Number(r.seq) }));
  }

  async function lastSeq(tenant: string): Promise<number | undefined> {
    const rows = await asTenant<{ last_seq: string }>(tenant, 'select last_seq from tenant_sync_state');
    return rows.length ? Number(rows[0].last_seq) : undefined;
  }

  const insertStudent = (c: PoolClient | null, tenant: string, id: string, name = 'S') =>
    c
      ? c.query("insert into students(id, tenant_id, name, card_code) values ($1,$2,$3,$4)", [id, tenant, name, `c-${id}`])
      : asTenant(tenant, 'insert into students(id, tenant_id, name, card_code) values ($1,$2,$3,$4)', [
          id,
          tenant,
          name,
          `c-${id}`,
        ]);

  it('records one compacted entry per entity with a per-tenant, gap-free seq', async () => {
    const s = randomUUID();
    await insertStudent(null, A, s);
    expect(await changes(A)).toEqual([{ seq: 1, entity: 'students', entity_id: s, op: 'upsert' }]);
    expect(await lastSeq(A)).toBe(1);

    await asTenant(A, "update students set name = 'renamed' where id = $1", [s]);
    expect(await changes(A)).toEqual([{ seq: 2, entity: 'students', entity_id: s, op: 'upsert' }]);

    await asTenant(A, 'update students set name = name where id = $1', [s]);
    expect(await changes(A)).toEqual([{ seq: 2, entity: 'students', entity_id: s, op: 'upsert' }]);
    expect(await lastSeq(A)).toBe(2);

    await asTenant(A, 'delete from students where id = $1', [s]);
    expect(await changes(A)).toEqual([{ seq: 3, entity: 'students', entity_id: s, op: 'delete' }]);
    expect(await lastSeq(A)).toBe(3);
  });

  it('stamps updated_at only when the row really changed', async () => {
    const s = randomUUID();
    await asTenant(A, "insert into students(id, tenant_id, name, card_code, updated_at) values ($1,$2,'n','c','2000-01-01')", [s, A]);
    await asTenant(A, 'update students set name = name where id = $1', [s]);
    const same = await tdb.owner.query(`select updated_at = '2000-01-01' as unchanged from students where id = $1`, [s]);
    expect(same.rows[0].unchanged).toBe(true);
    await asTenant(A, "update students set name = 'x' where id = $1", [s]);
    const bumped = await tdb.owner.query(`select updated_at > '2000-01-01' as bumped from students where id = $1`, [s]);
    expect(bumped.rows[0].bumped).toBe(true);
  });

  it('keeps counters per tenant and isolates sync rows by RLS', async () => {
    await insertStudent(null, A, randomUUID());
    await insertStudent(null, A, randomUUID());
    const sb = randomUUID();
    await insertStudent(null, B, sb);
    expect(await changes(B)).toEqual([{ seq: 1, entity: 'students', entity_id: sb, op: 'upsert' }]);
    expect(await lastSeq(B)).toBe(1);
    expect((await changes(A)).map((c) => c.seq)).toEqual([1, 2]);
    // A cannot see B's rows, and without a tenant context nothing is visible.
    expect((await changes(A)).some((c) => c.entity_id === sb)).toBe(false);
    expect((await tdb.app.query('select * from sync_changes')).rows).toEqual([]);
    expect((await tdb.app.query('select * from tenant_sync_state')).rows).toEqual([]);
  });

  it('app role cannot forge another tenant’s sync rows', async () => {
    await expect(
      asTenant(A, "insert into sync_changes(tenant_id, seq, entity, entity_id, op) values ($1, 99, 'students', $2, 'upsert')", [
        B,
        randomUUID(),
      ]),
    ).rejects.toThrow(/row-level security/);
    await expect(asTenant(A, 'insert into tenant_sync_state(tenant_id, last_seq) values ($1, 5)', [B])).rejects.toThrow(
      /row-level security/,
    );
  });

  it('record_sync_change and enable_change_feed are not executable by mudarris_app', async () => {
    const r = await tdb.owner.query(
      `select has_function_privilege('mudarris_app','record_sync_change()','EXECUTE') as rec,
              has_function_privilege('mudarris_app','enable_change_feed(regclass,text)','EXECUTE') as ena`,
    );
    expect(r.rows[0]).toEqual({ rec: false, ena: false });
  });

  it('enable_change_feed installs the id guard always and the touch trigger only when the table has updated_at', async () => {
    await tdb.owner.query('create table scratch_feed(id uuid primary key, tenant_id uuid not null)');
    await tdb.owner.query(`select enable_change_feed('scratch_feed')`);
    await tdb.owner.query('create table scratch_feed2(key uuid primary key, tenant_id uuid not null, updated_at timestamptz not null default now())');
    await tdb.owner.query(`select enable_change_feed('scratch_feed2', 'key')`);
    const { rows } = await tdb.owner.query(
      `select tgrelid::regclass::text as t, tgname from pg_trigger
       where tgrelid in ('scratch_feed'::regclass, 'scratch_feed2'::regclass) and not tgisinternal order by 1, 2`,
    );
    expect(rows).toEqual([
      { t: 'scratch_feed', tgname: 'sync_change_feed' },
      { t: 'scratch_feed', tgname: 'sync_forbid_id_change' },
      { t: 'scratch_feed2', tgname: 'sync_change_feed' },
      { t: 'scratch_feed2', tgname: 'sync_forbid_id_change' },
      { t: 'scratch_feed2', tgname: 'sync_touch_updated_at' },
    ]);
    const k = randomUUID();
    await tdb.owner.query('insert into scratch_feed2(key, tenant_id) values ($1, $2)', [k, A]);
    const c = await tdb.owner.query('select entity, entity_id from sync_changes where tenant_id = $1', [A]);
    expect(c.rows).toEqual([{ entity: 'scratch_feed2', entity_id: k }]);
    // The guard watches the configured id column ('key'), not 'id'.
    await expect(tdb.owner.query('update scratch_feed2 set key = $1 where key = $2', [randomUUID(), k])).rejects.toMatchObject({ code: '23514' });
    await expect(tdb.owner.query(`select enable_change_feed('scratch_feed', 'nope')`)).rejects.toThrow(/nope/);
  });

  describe('Review Focus 4: a concurrently committing row is never skipped', () => {
    /** Waits (bounded) until backend `pid` is blocked on an ungranted lock. */
    async function waitUntilBlocked(pid: number): Promise<void> {
      const deadline = Date.now() + 5_000;
      for (;;) {
        const r = await tdb.owner.query('select count(*)::int as n from pg_locks where pid = $1 and not granted', [pid]);
        if (r.rows[0].n > 0) return;
        if (Date.now() > deadline) throw new Error(`backend ${pid} never blocked`);
        await new Promise((res) => setTimeout(res, 20));
      }
    }

    async function race(endFirst: 'commit' | 'rollback') {
      const c1 = await tenantClient(A);
      const c2 = await tenantClient(A);
      try {
        const s1 = randomUUID();
        const s2 = randomUUID();
        await insertStudent(c1, A, s1); // holds seq 1, uncommitted
        const pid2 = (await c2.query<{ pid: number }>('select pg_backend_pid() as pid')).rows[0].pid;
        let done = false;
        const p2 = insertStudent(c2, A, s2).then((r) => {
          done = true;
          return r;
        });
        await new Promise((res) => setTimeout(res, 300));
        expect(done).toBe(false);
        await waitUntilBlocked(pid2);

        // A reader during the window sees nothing (and no counter).
        expect(await changes(A)).toEqual([]);
        expect(await lastSeq(A) ?? 0).toBe(0);

        await c1.query(endFirst);
        await p2;
        await c2.query('commit');
        return { s1, s2 };
      } finally {
        c1.release();
        c2.release();
      }
    }

    it('T2 blocks until T1 commits; feed then shows contiguous [1,2]', async () => {
      const { s1, s2 } = await race('commit');
      expect(await changes(A)).toEqual([
        { seq: 1, entity: 'students', entity_id: s1, op: 'upsert' },
        { seq: 2, entity: 'students', entity_id: s2, op: 'upsert' },
      ]);
      expect(await lastSeq(A)).toBe(2);
    });

    it('an aborted T1 leaves no gap: T2 takes seq 1', async () => {
      const { s2 } = await race('rollback');
      expect(await changes(A)).toEqual([{ seq: 1, entity: 'students', entity_id: s2, op: 'upsert' }]);
      expect(await lastSeq(A)).toBe(1);
    });
  });

  describe('SyncWriter', () => {
    it('serialises crossing updates without deadlock (lock taken first)', async () => {
      const [s1, s2] = [randomUUID(), randomUUID()];
      await insertStudent(null, A, s1);
      await insertStudent(null, A, s2);
      const initial = (await lastSeq(A))!;
      const writer = new SyncWriter(db, { changed: () => undefined });
      const touch = (first: string, second: string) =>
        writer.run(A, async (trx) => {
          await trx.updateTable('students').set({ name: sql`name || 'x'` }).where('id', '=', first).execute();
          await sql`select pg_sleep(0.2)`.execute(trx);
          await trx.updateTable('students').set({ name: sql`name || 'y'` }).where('id', '=', second).execute();
          return first;
        });
      const results = await Promise.all([touch(s1, s2), touch(s2, s1)]);
      expect(results.map((r) => r.result)).toEqual([s1, s2]);
      expect(results.map((r) => r.seq).sort((x, y) => x - y)).toEqual([initial + 2, initial + 4]);
      expect(await lastSeq(A)).toBe(initial + 4);
    });

    it('a throwing notifier never makes a committed write look failed', async () => {
      const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
      try {
        const writer = new SyncWriter(db, {
          changed: () => {
            throw new Error('redis down');
          },
        });
        const s = randomUUID();
        const r = await writer.run(A, async (trx) => {
          await trx.insertInto('students').values({ id: s, tenant_id: A, name: 'n', card_code: 'cc' }).execute();
          return 'ok';
        });
        expect(r).toEqual({ result: 'ok', seq: 1 });
        expect(await changes(A)).toEqual([{ seq: 1, entity: 'students', entity_id: s, op: 'upsert' }]);
        expect(warn).toHaveBeenCalledWith(expect.stringContaining('redis down'));
      } finally {
        warn.mockRestore();
      }
    });

    it('notifies after commit only when seq advanced', async () => {
      const calls: Array<[string, number]> = [];
      const notifier: SyncNotifier = { changed: (t, s) => calls.push([t, s]) };
      const writer = new SyncWriter(db, notifier);
      const s = randomUUID();

      const first = await writer.run(A, async (trx) => {
        await trx.insertInto('students').values({ id: s, tenant_id: A, name: 'n', card_code: 'cc' }).execute();
        return 'ok';
      });
      expect(first).toEqual({ result: 'ok', seq: 1 });
      expect(calls).toEqual([[A, 1]]);

      const noop = await writer.run(A, async (trx) => {
        await trx.updateTable('students').set({ name: sql`name` }).where('id', '=', s).execute();
      });
      expect(noop.seq).toBe(1);
      expect(calls).toHaveLength(1);

      await expect(
        writer.run(A, async (trx) => {
          await trx.updateTable('students').set({ name: 'z' }).where('id', '=', s).execute();
          throw new Error('boom');
        }),
      ).rejects.toThrow('boom');
      expect(calls).toHaveLength(1);
      expect(await lastSeq(A)).toBe(1);
    });
  });
});
