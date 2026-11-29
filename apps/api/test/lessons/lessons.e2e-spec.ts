import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

describe('lessons via commands', () => {
  let tdb: TestDb;
  let app: INestApplication;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb));
  });
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  });
  beforeEach(() => tdb.truncate());

  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  const scope = { subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', term: 'term1' };

  it('create dedupes by natural key (case-insensitive) and returns the existing id', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const [id1, id2] = [randomUUID(), randomUUID()];
    const r1 = await one(a.accessToken, 'lesson.create', { id: id1, ...scope, name: 'Algebra' });
    const r2 = await one(a.accessToken, 'lesson.create', { id: id2, ...scope, name: 'algebra' });
    expect(r1).toMatchObject({ status: 'applied', entityId: id1 });
    expect(r2).toMatchObject({ status: 'applied', entityId: id1 });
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
    expect((await tdb.owner.query("select 1 from audit_log where action = 'lesson.deleted' and entity_id = $1", [id])).rowCount).toBe(1);
    expect(await one(a.accessToken, 'entity.delete', { entity: 'lesson', id })).toMatchObject({ code: 'not_found' });
    expect(await one(a.accessToken, 'entity.delete', { entity: 'bogus', id })).toMatchObject({ code: 'validation_failed' });
  });
});
