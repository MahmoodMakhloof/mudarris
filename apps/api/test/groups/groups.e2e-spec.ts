import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('groups via commands', () => {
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
  const base = { name: 'Math A', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' };
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  const list = async (token: string) => (await http().get('/groups').set(bearer(token))).body;

  async function cashierSession(ownerToken: string): Promise<string> {
    const created = await http().post('/staff').set(bearer(ownerToken)).send({ email: 'cash@mail.com', displayName: 'C', role: 'cashier' });
    expect(created.status).toBe(201);
    const initial = created.body.initialPassword;
    const l = await http().post('/auth/login').send({ email: 'cash@mail.com', password: initial });
    await http()
      .post('/auth/change-password')
      .set(bearer(l.body.accessToken))
      .send({ currentPassword: initial, newPassword: 'newsecret123', refreshToken: l.body.refreshToken })
      .expect(204);
    return (await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken })).body.accessToken;
  }

  it('group.create stores money as a decimal string and GET /groups shows defaults', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = randomUUID();
    const r = await one(a.accessToken, 'group.create', { id, ...base, pricePerMonth: '250' });
    expect(r).toMatchObject({ status: 'applied', entityId: id });
    expect(await list(a.accessToken)).toEqual([
      {
        id, name: 'Math A', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', schedule: [], maxStudents: null,
        billingMode: 'monthly', pricePerMonth: '250.00', pricePerSession: '0.00', sessionsPerPayment: 1, chargeAbsence: false, isOnline: false, color: null, sortOrder: 0, status: 'active',
      },
    ]);
  });

  it('rejects invalid payloads with validation_failed', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const bad = [
      { ...base, stage: 'primary' },
      { ...base, pricePerMonth: 250.5 },
      { ...base, schedule: [{ day: 'monday', time: '25:00', durationMinutes: 60 }] },
    ];
    for (const b of bad) expect(await one(a.accessToken, 'group.create', { id: randomUUID(), ...b })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await list(a.accessToken)).toEqual([]);
  });

  it('accepts a valid schedule and re-create of the same id is already_exists', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = randomUUID();
    const schedule = [{ day: 'monday', time: '16:30', durationMinutes: 90, location: 'Hall 1' }];
    expect(await one(a.accessToken, 'group.create', { id, ...base, schedule })).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'group.create', { id, ...base })).toMatchObject({ status: 'rejected', code: 'already_exists' });
    expect((await list(a.accessToken))[0].schedule).toEqual(schedule);
  });

  it('group.patch applies, checks stage/grade consistency; delete tombstones and blocks later patches', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = randomUUID();
    await one(a.accessToken, 'group.create', { id, ...base });
    expect(await one(a.accessToken, 'group.patch', { id, fields: { color: '#C9A45C' } })).toMatchObject({ status: 'applied' });
    expect((await list(a.accessToken))[0].color).toBe('#C9A45C');
    expect(await one(a.accessToken, 'group.patch', { id, fields: { stage: 'primary' } })).toMatchObject({ status: 'rejected', code: 'validation_failed' });

    expect(await one(a.accessToken, 'entity.delete', { entity: 'group', id })).toMatchObject({ status: 'applied', entityId: id });
    expect(await list(a.accessToken)).toEqual([]);
    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    expect(feed.body.changes.find((c: { entity: string; id: string }) => c.entity === 'groups' && c.id === id)).toMatchObject({
      op: 'upsert',
      data: { status: 'deleted' },
    });
    const audit = await tdb.owner.query("select data from audit_log where action = 'group.deleted' and entity_id = $1", [id]);
    expect(audit.rows).toHaveLength(1);
    expect(audit.rows[0].data.before).toMatchObject({ id, ...base, color: '#C9A45C', status: 'active' });
    expect(await one(a.accessToken, 'group.patch', { id, fields: { name: 'X' } })).toMatchObject({ status: 'rejected', code: 'entity_deleted' });
  });

  it('a cashier cannot create or delete groups', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const cash = await cashierSession(a.accessToken);
    const id = randomUUID();
    await one(a.accessToken, 'group.create', { id, ...base });
    expect(await one(cash, 'group.create', { id: randomUUID(), ...base })).toMatchObject({ status: 'rejected', code: 'forbidden' });
    expect(await one(cash, 'entity.delete', { entity: 'group', id })).toMatchObject({ status: 'rejected', code: 'forbidden' });
  });

  it("another tenant's group id is not_found, identical to a random uuid", async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const id = randomUUID();
    await one(a.accessToken, 'group.create', { id, ...base });
    const cross = await one(b.accessToken, 'group.patch', { id, fields: { name: 'X' } });
    const random = await one(b.accessToken, 'group.patch', { id: randomUUID(), fields: { name: 'X' } });
    expect(cross).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect({ ...cross, commandId: '' }).toEqual({ ...random, commandId: '' });
    expect(await one(b.accessToken, 'entity.delete', { entity: 'group', id })).toMatchObject({ code: 'not_found' });
    expect((await list(a.accessToken))[0].name).toBe('Math A');
  });

  it('GET /groups requires view_groups', async () => {
    await http().get('/groups').expect(401);
  });

  it('the feed carries groups only to users with view_groups', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const id = randomUUID();
    await one(a.accessToken, 'group.create', { id, ...base });
    const without = await staffSession(app, a.accessToken, { email: 'no@mail.com', role: 'assistant', permissions: ['view_students'] });
    const withPerm = await staffSession(app, a.accessToken, { email: 'yes@mail.com', role: 'assistant', permissions: ['view_groups'] });
    const groupsIn = async (token: string) =>
      (await http().get('/sync/changes?after=0').set(bearer(token))).body.changes.filter((c: { entity: string }) => c.entity === 'groups');
    expect(await groupsIn(without)).toEqual([]);
    expect(await groupsIn(withPerm)).toEqual([expect.objectContaining({ id, op: 'upsert', data: expect.objectContaining({ name: 'Math A' }) })]);
    expect((await http().get('/groups').set(bearer(without))).status).toBe(403);
  });
});
