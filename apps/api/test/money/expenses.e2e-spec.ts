import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

describe('expenses', () => {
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

  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  const feed = async (token: string, after = 0) => {
    const r = await request(app.getHttpServer()).get(`/sync/changes?after=${after}`).set({ Authorization: `Bearer ${token}` });
    return { next: r.body.next as number, rows: r.body.changes.filter((c: { entity: string }) => c.entity === 'expenses') };
  };

  it('is saved, corrected and deleted, each time audited', async () => {
    const t = await signupTeacher(app, 'a@mail.com');
    const id = randomUUID();
    const e = { id, date: '2026-12-01', category: 'rent', amount: '1500.00', note: ' إيجار القاعة ' };
    expect(await one(t.accessToken, 'expense.save', e)).toMatchObject({ status: 'applied', entityId: id });
    const first = await feed(t.accessToken);
    expect(first.rows).toEqual([
      expect.objectContaining({ op: 'upsert', data: { id, date: '2026-12-01', category: 'rent', amount: '1500.00', note: 'إيجار القاعة', createdBy: t.userId } }),
    ]);
    expect(await one(t.accessToken, 'expense.save', { ...e, amount: '1600.00', note: '' })).toMatchObject({ status: 'applied' });
    expect((await feed(t.accessToken, first.next)).rows[0].data).toMatchObject({ amount: '1600.00', note: null });
    expect(await one(t.accessToken, 'expense.delete', { id })).toMatchObject({ status: 'applied' });
    expect(await one(t.accessToken, 'expense.delete', { id })).toMatchObject({ status: 'applied' });
    expect((await feed(t.accessToken, first.next)).rows).toEqual([expect.objectContaining({ id, op: 'delete' })]);
    const audit = await tdb.owner.query("select action, data from audit_log where entity = 'expense' order by at");
    expect(audit.rows.map((r) => r.action)).toEqual(['expense.saved', 'expense.saved', 'expense.deleted']);
    expect(audit.rows[1].data).toMatchObject({ before: { amount: '1500.00' }, after: { amount: '1600.00' } });
  });

  it('refuses what is not an expense, and an id that is somebody else’s', async () => {
    const t = await signupTeacher(app, 'a@mail.com');
    const u = await signupTeacher(app, 'b@mail.com');
    const e = { id: randomUUID(), date: '2026-12-01', category: 'rent', amount: '10.00' };
    for (const bad of [
      { ...e, amount: '0.00' },
      { ...e, amount: '-5.00' },
      { ...e, amount: '1000000.01' },
      { ...e, category: 'food' },
      { ...e, date: '2026-13-01' },
      { ...e, date: '2999-01-01' },
      { ...e, note: 'x'.repeat(201) },
      { ...e, more: 1 },
    ]) {
      expect([bad, (await one(t.accessToken, 'expense.save', bad)).code]).toEqual([bad, 'validation_failed']);
    }
    await one(t.accessToken, 'expense.save', e);
    expect((await one(u.accessToken, 'expense.save', { ...e, amount: '99.00' })).code).toBe('already_exists');
    expect(await one(u.accessToken, 'expense.delete', { id: e.id })).toMatchObject({ status: 'applied' });
    expect((await feed(u.accessToken)).rows).toEqual([]);
    expect((await tdb.owner.query('select amount from expenses')).rows).toEqual([{ amount: '10.00' }]);
  });

  it('needs view_reports, to write and to see', async () => {
    const t = await signupTeacher(app, 'a@mail.com');
    await one(t.accessToken, 'expense.save', { id: randomUUID(), date: '2026-12-01', category: 'other', amount: '10.00' });
    const http = () => request(app.getHttpServer());
    const made = await http().post('/staff').set({ Authorization: `Bearer ${t.accessToken}` }).send({ email: 'c@mail.com', displayName: 'C', role: 'cashier', permissions: ['collect_payments', 'view_payments', 'view_invoices'] });
    expect(made.status).toBe(201);
    const l = await http().post('/auth/login').send({ email: 'c@mail.com', password: made.body.initialPassword });
    await http().post('/auth/change-password').set({ Authorization: `Bearer ${l.body.accessToken}` }).send({ currentPassword: made.body.initialPassword, newPassword: 'newsecret123', refreshToken: l.body.refreshToken }).expect(204);
    const token = (await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken })).body.accessToken as string;
    expect((await one(token, 'expense.save', { id: randomUUID(), date: '2026-12-01', category: 'other', amount: '10.00' })).code).toBe('forbidden');
    expect((await feed(token)).rows).toEqual([]);
  });
});
