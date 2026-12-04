import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const ALPHA = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const card = () => Array.from({ length: 8 }, () => ALPHA[Math.floor(Math.random() * ALPHA.length)]).join('');

/** Written, owner-run (needs Postgres and Redis). */
describe('onboarding milestones end to end', () => {
  let tdb: TestDb;
  let app: INestApplication;
  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(() => tdb.truncate());

  const keys = async (tenantId: string) => (await tdb.owner.query('select key from onboarding_milestones where tenant_id = $1 order by key', [tenantId])).rows.map((r) => r.key);

  it('students_added is reached at the 5th active student, not before', async () => {
    const a = await signupTeacher(app, `o${randomUUID().slice(0, 6)}@mail.com`);
    for (let i = 0; i < 4; i++) await postCommands(app, a.accessToken, [cmd('student.create', { id: randomUUID(), cardCode: card(), name: 'S' })]);
    expect(await keys(a.tenantId)).not.toContain('students_added');
    await postCommands(app, a.accessToken, [cmd('student.create', { id: randomUUID(), cardCode: card(), name: 'S' })]);
    expect(await keys(a.tenantId)).toContain('students_added');
  });

  it('a rejected student.create writes no milestone and REST POST /students counts too', async () => {
    const a = await signupTeacher(app, `o${randomUUID().slice(0, 6)}@mail.com`);
    const bad = await postCommands(app, a.accessToken, [cmd('student.create', { id: 'not-a-uuid' })]);
    expect(bad.body.results[0].status).toBe('rejected');
    expect(await keys(a.tenantId)).toEqual([]);
    for (let i = 0; i < 5; i++) await request(app.getHttpServer()).post('/students').set('Authorization', `Bearer ${a.accessToken}`).send({ name: 'S' }).expect(201);
    expect(await keys(a.tenantId)).toContain('students_added');
  });
});
