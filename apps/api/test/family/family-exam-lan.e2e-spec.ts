import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { signLanProof, signLanTicket } from '../../src/exams/lan-proof';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyGet, familyToken } from '../support/family';
import { cmd, postCommands, signupTeacher } from '../support/sync';

/** GET /family/exam-lan/credentials: per-student LAN tickets (keys, never bearer tokens) + pre-signed challenges. */
describe('family exam LAN credentials', () => {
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

  const code8 = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });

  async function world() {
    const t = await signupTeacher(app, 'lan@mail.com');
    const ids = [randomUUID(), randomUUID()];
    for (const id of ids) {
      const r = await postCommands(app, t.accessToken, [cmd('student.create', { id, cardCode: code8(), name: 'S' })]);
      expect(r.body.results[0].status).toBe('applied');
    }
    return { ...t, s1: ids[0], s2: ids[1] };
  }
  const secrets = async (staff: string) => {
    const r = await request(app.getHttpServer()).get('/exams/lan-secret').set(bearer(staff));
    expect(r.status).toBe(200);
    return r.body as { current: { version: number; secret: string }; previous: { version: number; secret: string } | null };
  };

  it.each(['parent', 'student'] as const)('%s scope: 1 ticket and 10 challenges, no ETag, no-store, proofs verify', async (scope) => {
    const w = await world();
    const tok = await familyToken(app, w.accessToken, w.s1, scope);
    const r = await familyGet(app, tok, '/family/exam-lan/credentials');
    expect(r.status).toBe(200);
    expect(r.headers.etag).toBeUndefined();
    expect(r.headers['cache-control']).toBe('no-store');
    const sec = await secrets(w.accessToken);
    expect(Object.keys(r.body).sort()).toEqual(['challenges', 'studentId', 'tenantId', 'tickets']);
    expect(r.body.tenantId).toBe(w.tenantId);
    expect(r.body.studentId).toBe(w.s1);
    expect(r.body.tickets).toEqual([{ version: 1, ticket: signLanTicket(sec.current.secret, 1, w.s1) }]);
    expect(r.body.challenges).toHaveLength(10);
    for (const c of r.body.challenges) {
      expect(c.version).toBe(1);
      expect(c.nonce).toMatch(/^[A-Za-z0-9_-]{22}$/);
      expect(c.proof).toBe(signLanProof(sec.current.secret, 1, c.nonce));
    }
    expect(new Set(r.body.challenges.map((c: { nonce: string }) => c.nonce)).size).toBe(10);
    // The raw tenant secret is never returned.
    expect(JSON.stringify(r.body)).not.toContain(sec.current.secret);
  }, 90_000);

  it('after rotation: 2 tickets and 20 challenges, newest first, both verify', async () => {
    const w = await world();
    const tok = await familyToken(app, w.accessToken, w.s1, 'parent');
    expect((await familyGet(app, tok, '/family/exam-lan/credentials')).status).toBe(200);
    const rot = await request(app.getHttpServer()).post('/exams/lan-secret/rotate').set(bearer(w.accessToken));
    expect(rot.status).toBe(200);
    const sec = await secrets(w.accessToken);
    const r = await familyGet(app, tok, '/family/exam-lan/credentials');
    expect(r.status).toBe(200);
    expect(r.body.tickets).toEqual([
      { version: 2, ticket: signLanTicket(sec.current.secret, 2, w.s1) },
      { version: 1, ticket: signLanTicket(sec.previous!.secret, 1, w.s1) },
    ]);
    expect(r.body.challenges).toHaveLength(20);
    expect(r.body.challenges.slice(0, 10).every((c: { version: number }) => c.version === 2)).toBe(true);
    for (const c of r.body.challenges) {
      const s = c.version === 2 ? sec.current.secret : sec.previous!.secret;
      expect(c.proof).toBe(signLanProof(s, c.version, c.nonce));
    }
  }, 90_000);

  it("a student's ticket never verifies for a sibling student", async () => {
    const w = await world();
    const t1 = await familyToken(app, w.accessToken, w.s1, 'student');
    const t2 = await familyToken(app, w.accessToken, w.s2, 'student');
    const a = (await familyGet(app, t1, '/family/exam-lan/credentials')).body;
    const b = (await familyGet(app, t2, '/family/exam-lan/credentials')).body;
    expect(a.studentId).toBe(w.s1);
    expect(b.studentId).toBe(w.s2);
    expect(a.tickets[0].ticket).not.toBe(b.tickets[0].ticket);
    const sec = await secrets(w.accessToken);
    expect(a.tickets[0].ticket).not.toBe(signLanTicket(sec.current.secret, 1, w.s2));
  }, 90_000);

  it('a second tenant gets its own tenantId, tickets and challenges; none verify under tenant 1', async () => {
    const w = await world();
    const t2 = await signupTeacher(app, 'lan2@mail.com');
    const sid2 = randomUUID();
    expect((await postCommands(app, t2.accessToken, [cmd('student.create', { id: sid2, cardCode: code8(), name: 'S' })])).body.results[0].status).toBe('applied');
    const a = (await familyGet(app, await familyToken(app, w.accessToken, w.s1, 'parent'), '/family/exam-lan/credentials')).body;
    const b = (await familyGet(app, await familyToken(app, t2.accessToken, sid2, 'parent'), '/family/exam-lan/credentials')).body;
    const sec1 = await secrets(w.accessToken);
    const sec2 = await secrets(t2.accessToken);
    expect(a.tickets[0].ticket).toBe(signLanTicket(sec1.current.secret, 1, w.s1));
    expect(b.tenantId).toBe(t2.tenantId);
    expect(b.tenantId).not.toBe(a.tenantId);
    expect(b.tickets[0].ticket).toBe(signLanTicket(sec2.current.secret, 1, sid2));
    expect(b.tickets[0].ticket).not.toBe(signLanTicket(sec1.current.secret, 1, sid2));
    for (const c of b.challenges) {
      expect(c.proof).toBe(signLanProof(sec2.current.secret, 1, c.nonce));
      expect(c.proof).not.toBe(signLanProof(sec1.current.secret, 1, c.nonce));
    }
  }, 90_000);

  it('is limited to 10 requests/min per device (429 envelope)', async () => {
    const w = await world();
    const tok = await familyToken(app, w.accessToken, w.s1, 'parent');
    for (let i = 0; i < 10; i++) expect((await familyGet(app, tok, '/family/exam-lan/credentials')).status).toBe(200);
    const r = await familyGet(app, tok, '/family/exam-lan/credentials');
    expect(r.status).toBe(429);
    expect(r.body.error.code).toBe('rate_limited');
  }, 90_000);

  it('a query key is 400 validation_failed', async () => {
    const w = await world();
    const tok = await familyToken(app, w.accessToken, w.s1, 'parent');
    const r = await familyGet(app, tok, '/family/exam-lan/credentials?x=1');
    expect(r.status).toBe(400);
    expect(r.body.error.code).toBe('validation_failed');
  }, 90_000);

  it('missing, bogus and revoked device tokens are 401', async () => {
    const w = await world();
    const tok = await familyToken(app, w.accessToken, w.s1, 'parent');
    expect((await request(app.getHttpServer()).get('/family/exam-lan/credentials')).status).toBe(401);
    expect((await familyGet(app, 'not-a-token', '/family/exam-lan/credentials')).status).toBe(401);
    const list = await request(app.getHttpServer()).get(`/students/${w.s1}/devices`).set(bearer(w.accessToken));
    const del = await request(app.getHttpServer()).delete(`/students/${w.s1}/devices/${list.body[0].id}`).set(bearer(w.accessToken));
    expect(del.status).toBe(204);
    const r = await familyGet(app, tok, '/family/exam-lan/credentials');
    expect(r.status).toBe(401);
    expect(r.body.error.code).toBe('unauthorized');
  }, 90_000);
});
