import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('lessons via commands', () => {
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

  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  const scope = { subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', term: 'term1' };

  it('create dedupes by natural key (case-insensitive) and returns the existing id', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const [id1, id2] = [randomUUID(), randomUUID()];
    const r1 = await one(a.accessToken, 'lesson.create', { id: id1, ...scope, name: 'Algebra' });
    const r2 = await one(a.accessToken, 'lesson.create', { id: id2, ...scope, name: 'algebra' });
    expect(r1).toMatchObject({ status: 'applied', entityId: id1 });
    expect(r2).toMatchObject({ status: 'applied', entityId: id1, data: { canonicalId: id1 } });
    const rows = await tdb.owner.query('select id from lessons where tenant_id = $1', [a.tenantId]);
    expect(rows.rows).toEqual([{ id: id1 }]);
    expect(await one(a.accessToken, 'lesson.create', { id: id1, ...scope, name: 'Other' })).toMatchObject({ status: 'rejected', code: 'already_exists' });
  });

  it('patch renames, rejects a natural-key collision and a bad grade', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const [id1, id2] = [randomUUID(), randomUUID()];
    await one(a.accessToken, 'lesson.create', { id: id1, ...scope, name: 'Algebra' });
    await one(a.accessToken, 'lesson.create', { id: id2, ...scope, name: 'Geometry' });
    expect(await one(a.accessToken, 'lesson.patch', { id: id2, fields: { name: 'Trig' } })).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'lesson.patch', { id: id2, fields: { name: 'ALGEBRA' } })).toMatchObject({ status: 'rejected', code: 'already_exists' });
    expect(await one(a.accessToken, 'lesson.patch', { id: id2, fields: { stage: 'primary' } })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, 'lesson.patch', { id: randomUUID(), fields: { name: 'x' } })).toMatchObject({ code: 'not_found' });
  });

  it('entity.delete lesson hard-deletes, tombstones in the feed and audits', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = randomUUID();
    await one(a.accessToken, 'lesson.create', { id, ...scope, name: 'Algebra' });
    expect(await one(a.accessToken, 'entity.delete', { entity: 'lesson', id })).toMatchObject({ status: 'applied' });
    const feed = await request(app.getHttpServer()).get('/sync/changes?after=0').set(bearer(a.accessToken));
    expect(feed.body.changes.find((c: { id: string }) => c.id === id)).toMatchObject({ entity: 'lessons', op: 'delete', data: null });
    const audit = await tdb.owner.query("select data from audit_log where action = 'lesson.deleted' and entity_id = $1", [id]);
    expect(audit.rows).toEqual([{ data: { before: { id, ...scope, name: 'Algebra', sortOrder: 0 } } }]);
    expect(await one(a.accessToken, 'entity.delete', { entity: 'lesson', id })).toMatchObject({ code: 'not_found' });
    expect(await one(a.accessToken, 'entity.delete', { entity: 'bogus', id })).toMatchObject({ code: 'validation_failed' });
  });

  it('R15: a deduplicated create records the client id as an alias; patch and delete naming the alias hit the canonical lesson', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const [canonical, alias] = [randomUUID(), randomUUID()];
    await one(a.accessToken, 'lesson.create', { id: canonical, ...scope, name: 'Algebra' });
    // Device B created the same lesson offline under its own id.
    expect(await one(a.accessToken, 'lesson.create', { id: alias, ...scope, name: 'ALGEBRA' })).toEqual(
      expect.objectContaining({ status: 'applied', entityId: canonical, data: { canonicalId: canonical } }),
    );
    expect((await tdb.owner.query('select alias_id, lesson_id from lesson_aliases where tenant_id = $1', [a.tenantId])).rows).toEqual([
      { alias_id: alias, lesson_id: canonical },
    ]);
    // A second create naming the alias (new command id) gives the same answer and writes nothing.
    expect(await one(a.accessToken, 'lesson.create', { id: alias, ...scope, name: 'Algebra' })).toMatchObject({ status: 'applied', entityId: canonical });

    // B's queued patch still names its own id.
    expect(await one(a.accessToken, 'lesson.patch', { id: alias, fields: { name: 'Algebra I' } })).toEqual(
      expect.objectContaining({ status: 'applied', entityId: canonical, data: { canonicalId: canonical } }),
    );
    expect((await tdb.owner.query('select id, name from lessons where tenant_id = $1', [a.tenantId])).rows).toEqual([{ id: canonical, name: 'Algebra I' }]);

    // ... and so does its delete.
    expect(await one(a.accessToken, 'entity.delete', { entity: 'lesson', id: alias })).toMatchObject({ status: 'applied', entityId: canonical });
    expect((await tdb.owner.query('select 1 from lessons where tenant_id = $1', [a.tenantId])).rowCount).toBe(0);
    expect((await tdb.owner.query('select 1 from lesson_aliases where tenant_id = $1', [a.tenantId])).rowCount).toBe(0); // cascade
    expect(await one(a.accessToken, 'lesson.patch', { id: alias, fields: { name: 'x' } })).toMatchObject({ code: 'not_found' });
  });

  it('aliases are tenant-scoped: another tenant cannot resolve them', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const [canonical, alias] = [randomUUID(), randomUUID()];
    await one(a.accessToken, 'lesson.create', { id: canonical, ...scope, name: 'Algebra' });
    await one(a.accessToken, 'lesson.create', { id: alias, ...scope, name: 'Algebra' });
    expect(await one(b.accessToken, 'lesson.patch', { id: alias, fields: { name: 'x' } })).toMatchObject({ code: 'not_found' });
    expect(await one(b.accessToken, 'entity.delete', { entity: 'lesson', id: alias })).toMatchObject({ code: 'not_found' });
  });

  it('the feed carries lessons only to users with view_exams', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = randomUUID();
    await one(a.accessToken, 'lesson.create', { id, ...scope, name: 'Algebra' });
    const without = await staffSession(app, a.accessToken, { email: 'no@mail.com', role: 'assistant', permissions: ['view_groups'] });
    const withPerm = await staffSession(app, a.accessToken, { email: 'yes@mail.com', role: 'assistant', permissions: ['view_exams'] });
    const lessonsIn = async (token: string) =>
      (await request(app.getHttpServer()).get('/sync/changes?after=0').set(bearer(token))).body.changes.filter((c: { entity: string }) => c.entity === 'lessons');
    expect(await lessonsIn(without)).toEqual([]);
    expect(await lessonsIn(withPerm)).toEqual([expect.objectContaining({ id, op: 'upsert', data: expect.objectContaining({ name: 'Algebra' }) })]);
  });
});
