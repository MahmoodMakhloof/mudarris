import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { FeedRegistry } from '../../src/sync/feed.registry';
import { Permission } from '../../src/permissions/permission.enum';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { signupTeacher } from '../support/sync';

describe('GET /sync/changes', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const http = () => request(app.getHttpServer());
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const feed = (token: string, qs: string) => http().get(`/sync/changes?${qs}`).set(bearer(token));
  async function addStudent(token: string, name: string): Promise<string> {
    const r = await http().post('/students').set(bearer(token)).send({ name });
    expect(r.status).toBe(201);
    return r.body.id;
  }

  async function staffSession(ownerToken: string, email: string, permissions: string[] = ['view_groups']): Promise<string> {
    const created = await http()
      .post('/staff')
      .set(bearer(ownerToken))
      .send({ email: email, displayName: 'Staff', role: 'assistant', permissions });
    expect(created.status).toBe(201);
    const initial = created.body.initialPassword;
    const l = await http().post('/auth/login').send({ email: email, password: initial });
    await http()
      .post('/auth/change-password')
      .set(bearer(l.body.accessToken))
      .send({ currentPassword: initial, newPassword: 'newsecret123', refreshToken: l.body.refreshToken })
      .expect(204);
    const rf = await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken });
    return rf.body.accessToken;

  }

  it('returns upserts in seq order with hydrated data, paginates, and compacts updates', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const ids = [await addStudent(a.accessToken, 'S1'), await addStudent(a.accessToken, 'S2'), await addStudent(a.accessToken, 'S3')];

    const all = await feed(a.accessToken, 'after=0');
    expect(all.status).toBe(200);
    // signup writes two rows: seq 1 is the default teacher profile, seq 2 the billing summary (Phase 6)
    expect(all.body.changes.map((c: { seq: number }) => c.seq)).toEqual([1, 2, 3, 4, 5]);
    expect(all.body.changes[0]).toMatchObject({ entity: 'teacher_profiles', id: a.tenantId });
    expect(all.body.changes[1]).toMatchObject({ entity: 'tenant_billing_summary', id: a.tenantId });
    expect(all.body.changes.slice(2).map((c: { id: string }) => c.id)).toEqual(ids);
    expect(all.body.changes[2]).toMatchObject({ entity: 'students', op: 'upsert', data: { id: ids[0], name: 'S1' } });
    expect(all.body).toMatchObject({ next: 5, hasMore: false });
    expect(all.body.permsKey).toMatch(/^[0-9a-f]{16}$/);

    const p1 = await feed(a.accessToken, 'after=0&limit=2');
    expect(p1.body.changes).toHaveLength(2);
    expect(p1.body).toMatchObject({ hasMore: true, next: 2 });
    const p2 = await feed(a.accessToken, 'after=2&limit=2');
    expect(p2.body.changes).toHaveLength(2);
    expect(p2.body).toMatchObject({ hasMore: true, next: 4 });
    const p3 = await feed(a.accessToken, 'after=4&limit=2');
    expect(p3.body.changes).toHaveLength(1);
    expect(p3.body).toMatchObject({ hasMore: false, next: 5 });

    await tdb.owner.query("update students set name='S1b' where id=$1", [ids[0]]);
    const after = await feed(a.accessToken, 'after=0');
    expect(after.body.changes.map((c: { id: string }) => c.id)).toEqual([a.tenantId, a.tenantId, ids[1], ids[2], ids[0]]);
    expect(after.body.changes[4].data.name).toBe('S1b');
    expect(after.body.next).toBe(6);
  });

  it('isolates tenants, rejects a cursor ahead of head, and validates the query', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    for (const n of ['S1', 'S2', 'S3']) await addStudent(a.accessToken, n);
    const fb = await feed(b.accessToken, 'after=0');
    // b sees only its own signup rows (profile, billing summary), none of a's students
    expect(fb.body).toMatchObject({ next: 2, hasMore: false });
    expect(fb.body.changes.map((c: { entity: string; id: string }) => [c.entity, c.id])).toEqual([
      ['teacher_profiles', b.tenantId],
      ['tenant_billing_summary', b.tenantId],
    ]);

    const ahead = await feed(a.accessToken, 'after=99');
    expect(ahead.status).toBe(409);
    expect(ahead.body.error.code).toBe('cursor_ahead');
    // a cursor exactly at the head (2 signup rows + 3 students) is fine
    expect((await feed(a.accessToken, 'after=5')).status).toBe(200);
    for (const qs of ['after=-1', 'after=0&limit=1001', 'after=0&limit=0', 'after=abc']) {
      const r = await feed(a.accessToken, qs);
      expect([qs, r.status, r.body.error?.code]).toEqual([qs, 400, 'validation_failed']);
    }
    expect((await http().get('/sync/changes?after=0')).status).toBe(401);
  });

  it('hides entities the caller may not view but still advances the cursor; permsKey differs', async () => {
    const owner = await signupTeacher(app, 'o@mail.com');
    for (const n of ['S1', 'S2', 'S3']) await addStudent(owner.accessToken, n);
    const staffToken = await staffSession(owner.accessToken, 's@mail.com');

    const s = await feed(staffToken, 'after=0');
    expect(s.status).toBe(200);
    // students are hidden from this staff; the profile and the billing summary (permission null) are not
    expect(s.body).toMatchObject({ next: 5, hasMore: false });
    expect(s.body.changes.map((c: { entity: string }) => c.entity)).toEqual(['teacher_profiles', 'tenant_billing_summary']);
    const o = await feed(owner.accessToken, 'after=0');
    expect(o.body.changes).toHaveLength(5);
    expect(s.body.permsKey).not.toBe(o.body.permsKey);
  });

  it('never skips a row whose transaction commits later (uncommitted write is invisible, next stays put)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    for (const n of ['S1', 'S2', 'S3']) await addStudent(a.accessToken, n);

    const c = await tdb.app.connect();
    try {
      await c.query('begin');
      await c.query("select set_config('app.tenant_id', $1, true)", [a.tenantId]);
      await c.query(
        'insert into tenant_sync_state as s (tenant_id, last_seq) values ($1, 0) on conflict (tenant_id) do update set last_seq = s.last_seq',
        [a.tenantId],
      );
      await c.query("insert into students(id, tenant_id, name, card_code) values (gen_random_uuid(), $1, 'Late', 'LATECODE')", [a.tenantId]);

      // head is 5 here: 2 signup rows + 3 students
      const during = await feed(a.accessToken, 'after=5');
      expect(during.status).toBe(200);
      expect(during.body).toMatchObject({ changes: [], next: 5 });

      await c.query('commit');
    } finally {
      c.release();
    }
    const done = await feed(a.accessToken, 'after=5');
    expect(done.body.changes).toHaveLength(1);
    expect(done.body.changes[0]).toMatchObject({ seq: 6, data: { name: 'Late' } });
    expect(done.body.next).toBe(6);
  });

  it('pages past a hidden entity type: non-final next is the last returned seq, next page returns the rest', async () => {
    const owner = await signupTeacher(app, 'o@mail.com');
    app.get(FeedRegistry, { strict: false }).register({
      entity: 'hidden_things',
      permission: Permission.ManageBackup,
      load: async (_trx, ids) => new Map(ids.map((id) => [id, { id }])),
    });
    // seq 1 = profile, 2 = billing summary (both from signup), 3 = S1, then two hidden rows at 4 and 5
    await addStudent(owner.accessToken, 'S1');
    await tdb.owner.query(
      "insert into sync_changes(tenant_id, seq, entity, entity_id, op) values ($1,4,'hidden_things',gen_random_uuid(),'upsert'),($1,5,'hidden_things',gen_random_uuid(),'upsert')",
      [owner.tenantId],
    );
    await tdb.owner.query('update tenant_sync_state set last_seq = 5 where tenant_id = $1', [owner.tenantId]);
    await addStudent(owner.accessToken, 'S5');
    const staffToken = await staffSession(owner.accessToken, 's@mail.com', ['view_students']);

    const p1 = await feed(staffToken, 'after=0&limit=2');
    expect(p1.body.changes.map((c: { seq: number }) => c.seq)).toEqual([1, 2]);
    expect(p1.body).toMatchObject({ hasMore: true, next: 2 });
    const p2 = await feed(staffToken, 'after=2&limit=2');
    expect(p2.body.changes.map((c: { seq: number }) => c.seq)).toEqual([3, 6]);
    expect(p2.body).toMatchObject({ hasMore: false, next: 6 });
  });
});
