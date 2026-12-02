import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { FamilyAuthGuard } from '../../src/family/family-auth.guard';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyGet, familyToken } from '../support/family';
import { signupTeacher } from '../support/sync';
import { randomUUID } from 'node:crypto';
import { cmd, postCommands } from '../support/sync';

describe('family read foundation', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { trustProxy: 1 }));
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
  const code8 = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');

  async function world(email = 'a@mail.com') {
    const t = await signupTeacher(app, email);
    const studentId = randomUUID();
    const r = await postCommands(app, t.accessToken, [cmd('student.create', { id: studentId, cardCode: code8(), name: 'Omar' })]);
    expect(r.body.results[0].status).toBe('applied');
    return { ...t, studentId };
  }

  it('/family/me: ETag headers, 304 on If-None-Match', async () => {
    const w = await world();
    const tok = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const r = await familyGet(app, tok, '/family/me');
    expect(r.status).toBe(200);
    expect(r.headers.etag).toMatch(/^"f1\.[A-Za-z0-9_-]{22}"$/);
    expect(r.headers['cache-control']).toBe('private, no-cache');
    expect(r.headers.vary).toContain('Authorization');
    const again = await familyGet(app, tok, '/family/me', { 'If-None-Match': r.headers.etag });
    expect(again.status).toBe(304);
    expect(again.text).toBe('');
    expect(again.headers.etag).toBe(r.headers.etag);
    expect(again.headers['cache-control']).toBe('private, no-cache');
  }, 90_000);

  it('RF2: revoked device / rotated code cannot ride a cached ETag; scope is part of the ETag', async () => {
    const w = await world();
    const parent = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const student = await familyToken(app, w.accessToken, w.studentId, 'student');
    const e = (await familyGet(app, parent, '/family/me')).headers.etag;
    const s = await familyGet(app, student, '/family/me', { 'If-None-Match': e });
    expect(s.status).toBe(200);
    expect(s.headers.etag).not.toBe(e);

    const parentDev = (await tdb.owner.query("select d.id from family_devices d join access_codes c on c.id=d.access_code_id where c.scope='parent'")).rows[0].id as string;
    expect((await http().delete(`/students/${w.studentId}/devices/${parentDev}`).set(bearer(w.accessToken))).status).toBe(204);
    expect((await familyGet(app, parent, '/family/me', { 'If-None-Match': e })).status).toBe(401);

    const p2 = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const e2 = (await familyGet(app, p2, '/family/me')).headers.etag;
    await http().post(`/students/${w.studentId}/access-codes/parent/rotate`).set(bearer(w.accessToken));
    const r = await familyGet(app, p2, '/family/me', { 'If-None-Match': e2 });
    expect(r.status).toBe(401);
    expect(r.body.error.code).toBe('unauthorized');
  }, 90_000);

  it('RF2: deleted student is 401 even when code and device rows are re-activated', async () => {
    const w = await world();
    const tok = await familyToken(app, w.accessToken, w.studentId, 'parent');
    expect((await familyGet(app, tok, '/family/me')).status).toBe(200);
    const del = await postCommands(app, w.accessToken, [cmd('entity.delete', { entity: 'student', id: w.studentId })]);
    expect(del.body.results[0].status).toBe('applied');
    expect((await familyGet(app, tok, '/family/me')).status).toBe(401);
    await tdb.owner.query('update access_codes set active = true where id in (select access_code_id from family_devices)');
    await tdb.owner.query('update family_devices set revoked_at = null');
    const r = await familyGet(app, tok, '/family/me');
    expect(r.status).toBe(401);
    expect(r.body.error.message).toBe('Invalid device token');
  }, 90_000);

  it('121st request in a minute from one device is 429; another device is unaffected', async () => {
    const w = await world();
    const a = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const b = await familyToken(app, w.accessToken, w.studentId, 'student');
    for (let i = 0; i < 120; i++) expect((await familyGet(app, a, '/family/me')).status).toBe(200);
    const over = await familyGet(app, a, '/family/me');
    expect(over.status).toBe(429);
    expect(over.body.error.code).toBe('rate_limited');
    expect((await familyGet(app, b, '/family/me')).status).toBe(200);
  }, 90_000);

  it('31st bad token per IP is 429 before any DB lookup; a blocked IP is 429 for everyone (even valid tokens) until the window ends', async () => {
    const w = await world();
    const good = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const ip = { 'X-Forwarded-For': '203.0.113.9' };
    const lookup = jest.spyOn(FamilyAuthGuard.prototype as unknown as { lookup: () => unknown }, 'lookup');
    try {
      for (let i = 0; i < 30; i++) expect((await familyGet(app, `bad${i}`, '/family/me', ip)).status).toBe(401);
      expect(lookup).toHaveBeenCalledTimes(30);
      for (const t of ['bad-x', 'bad-y']) expect((await familyGet(app, t, '/family/me', ip)).status).toBe(429);
      expect((await http().get('/family/me').set(ip)).status).toBe(429);
      expect((await familyGet(app, good, '/family/me', ip)).status).toBe(429);
      expect(lookup).toHaveBeenCalledTimes(30); // none of the blocked requests reached family_device_lookup
    } finally {
      lookup.mockRestore();
    }
    // Another IP is unaffected.
    expect((await familyGet(app, good, '/family/me', { 'X-Forwarded-For': '203.0.113.10' })).status).toBe(200);
  }, 90_000);

  it('700 reads from 6 devices behind one IP all pass (global IP limiter skipped)', async () => {
    const w = await world();
    const toks: string[] = [];
    for (let i = 0; i < 6; i++) toks.push(await familyToken(app, w.accessToken, w.studentId, i % 2 ? 'student' : 'parent'));
    // rotate revokes earlier same-scope devices; keep only the last of each scope plus extra redeems of fresh codes
    const ip = { 'X-Forwarded-For': '198.51.100.7' };
    const live = [toks[4], toks[5]];
    const extra = await (async () => {
      const c = (await http().get(`/students/${w.studentId}/access-codes`).set(bearer(w.accessToken))).body as { parent: string; student: string };
      const out: string[] = [];
      for (const code of [c.parent, c.parent, c.student, c.student]) out.push((await http().post('/family/redeem').send({ code })).body.deviceToken);
      return out;
    })();
    const all = [...live, ...extra];
    expect(all).toHaveLength(6);
    const statuses: number[] = [];
    for (let i = 0; i < 700; i++) statuses.push((await familyGet(app, all[i % 6], '/family/me', ip)).status);
    expect(statuses.filter((s) => s !== 200)).toEqual([]);
  }, 120_000);

  it('suspended tenant still reads', async () => {
    const w = await world();
    const tok = await familyToken(app, w.accessToken, w.studentId, 'parent');
    await tdb.owner.query("update tenants set status = 'suspended'");
    expect((await familyGet(app, tok, '/family/me')).status).toBe(200);
  }, 90_000);
});
