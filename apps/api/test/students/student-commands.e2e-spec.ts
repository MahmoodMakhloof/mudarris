import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

describe('students via commands', () => {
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
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  const get = async (token: string, id: string) => (await http().get(`/students/${id}`).set(bearer(token))).body;
  const head = async (token: string) => (await http().get('/sync/changes?after=0').set(bearer(token))).body.next as number;
  const code = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');
  const make = (token: string, extra: object = {}) => {
    const id = randomUUID();
    return one(token, 'student.create', { id, cardCode: code(), name: 'Omar', ...extra }).then((r) => ({ r, id }));
  };

  it('student.create normalises phone, defaults, join date, and creates both access codes', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    // "Today" exactly as the server computes it (DB clock, tenant zone), read on both sides
    // of the request so a run across Cairo midnight still passes.
    const cairoToday = async () =>
      (await tdb.owner.query("select to_char((now() at time zone 'Africa/Cairo')::date, 'YYYY-MM-DD') as d")).rows[0].d as string;
    const before = await cairoToday();
    const { r, id } = await make(a.accessToken, { parentPhone: '+20 101 234 5678' });
    const after = await cairoToday();
    expect(r).toMatchObject({ status: 'applied', entityId: id });
    const v = await get(a.accessToken, id);
    expect([before, after]).toContain(v.joinDate);
    expect(v).toMatchObject({ id, name: 'Omar', parentPhone: '01012345678', phone: null, discountType: 'none', discountValue: '0.00', discountIsPercent: true, status: 'active', deletedAt: null, isPrivate: false });
    const codes = await tdb.owner.query('select scope from access_codes where student_id=$1 order by scope', [id]);
    expect(codes.rows).toEqual([{ scope: 'parent' }, { scope: 'student' }]);
  });

  it('cardCode collision assigns a fresh code and returns it', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const first = await make(a.accessToken);
    const used = (await get(a.accessToken, first.id)).cardCode;
    const { r, id } = await make(a.accessToken, { cardCode: used });
    expect(r.status).toBe('applied');
    expect((r.data as { cardCode: string }).cardCode).not.toBe(used);
    expect((await get(a.accessToken, id)).cardCode).toBe((r.data as { cardCode: string }).cardCode);
    const codes = await tdb.owner.query('select 1 from access_codes where student_id=$1', [id]);
    expect(codes.rowCount).toBe(2);
  });

  it('discountType free needs a known exemption reason', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    expect((await make(a.accessToken, { discountType: 'free' })).r).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect((await make(a.accessToken, { discountType: 'free', exemptionReason: 'nope' })).r).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect((await make(a.accessToken, { discountType: 'free', exemptionReason: 'father_deceased' })).r.status).toBe('applied');
  });

  it('groupId must be a live group of the tenant', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const g = randomUUID();
    await one(a.accessToken, 'group.create', { id: g, name: 'G', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' });
    expect((await make(a.accessToken, { groupId: g })).r.status).toBe('applied');
    await one(a.accessToken, 'entity.delete', { entity: 'group', id: g });
    expect((await make(a.accessToken, { groupId: g })).r).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect((await make(a.accessToken, { groupId: randomUUID() })).r).toMatchObject({ status: 'rejected', code: 'not_found' });
  });

  it('patches from two devices on different fields both survive; a repeat bumps no seq', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { id } = await make(a.accessToken);
    expect(await one(a.accessToken, 'student.patch', { id, fields: { phone: '01012345678' } })).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'student.patch', { id, fields: { discountType: 'custom', discountValue: '100.00', discountIsPercent: false } })).toMatchObject({ status: 'applied' });
    expect(await get(a.accessToken, id)).toMatchObject({ phone: '01012345678', discountType: 'custom', discountValue: '100.00', discountIsPercent: false });
    const before = await head(a.accessToken);
    expect(await one(a.accessToken, 'student.patch', { id, fields: { phone: '01012345678' } })).toMatchObject({ status: 'applied' });
    expect(await head(a.accessToken)).toBe(before);
  });

  it('patch validates merged state (percent > 100) and unknown/forbidden fields', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { id } = await make(a.accessToken);
    expect(await one(a.accessToken, 'student.patch', { id, fields: { discountValue: '150.00' } })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, 'student.patch', { id, fields: { cardCode: 'AAAAAAAA' } })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(a.accessToken, 'student.patch', { id, fields: { discountType: 'free' } })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
  });

  it("another tenant's student is not_found, byte-identical to a random uuid, and untouched", async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const { id } = await make(b.accessToken);
    const seq = await head(b.accessToken);
    const strip = (r: object) => JSON.stringify({ ...r, commandId: undefined });
    const cross = await one(a.accessToken, 'student.patch', { id, fields: { name: 'x' } });
    const rnd = await one(a.accessToken, 'student.patch', { id: randomUUID(), fields: { name: 'x' } });
    expect(cross).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect(strip(cross)).toBe(strip(rnd));
    expect((await get(b.accessToken, id)).name).toBe('Omar');
    expect(await head(b.accessToken)).toBe(seq);
  });

  it('entity.delete student: permission, soft delete, feed tombstone, audit, entity_deleted', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { id } = await make(a.accessToken);
    const created = await http().post('/staff').set(bearer(a.accessToken)).send({ email: 'as@mail.com', displayName: 'A', role: 'assistant' });
    const initial = created.body.initialPassword;
    const l = await http().post('/auth/login').send({ email: 'as@mail.com', password: initial });
    await http().post('/auth/change-password').set(bearer(l.body.accessToken)).send({ currentPassword: initial, newPassword: 'newsecret123', refreshToken: l.body.refreshToken }).expect(204);
    const tok = (await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken })).body.accessToken;
    expect(await one(tok, 'entity.delete', { entity: 'student', id })).toMatchObject({ status: 'rejected', code: 'forbidden' });

    expect(await one(a.accessToken, 'entity.delete', { entity: 'student', id })).toMatchObject({ status: 'applied' });
    const list = await http().get('/students').set(bearer(a.accessToken));
    expect(list.body.map((s: { id: string }) => s.id)).not.toContain(id);
    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    expect(feed.body.changes.find((c: { entity: string; id: string }) => c.entity === 'students' && c.id === id)).toMatchObject({ op: 'upsert', data: { id, deletedAt: expect.any(String) } });
    const audit = await tdb.owner.query("select data from audit_log where action='student.deleted' and entity_id=$1", [id]);
    expect(audit.rowCount).toBe(1);
    expect(audit.rows[0].data).toMatchObject({ before: { id, name: 'Omar' } });
    expect(await one(a.accessToken, 'student.patch', { id, fields: { name: 'y' } })).toMatchObject({ status: 'rejected', code: 'entity_deleted' });
  });

  it('Phase 1 POST /students still returns {id,name,cardCode} and reaches the feed', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const res = await http().post('/students').set(bearer(a.accessToken)).send({ name: 'Omar' });
    expect(res.status).toBe(201);
    expect(Object.keys(res.body).sort()).toEqual(['cardCode', 'id', 'name']);
    const feed = await http().get('/sync/changes?after=0').set(bearer(a.accessToken));
    expect(feed.body.changes.some((c: { entity: string; id: string }) => c.entity === 'students' && c.id === res.body.id)).toBe(true);
  });

  it('rejects impossible joinDate values with validation_failed (no retry)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    for (const joinDate of ['2026-13-45', '2026-02-30', '2026-00-10']) {
      expect((await make(a.accessToken, { joinDate })).r).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    }
    expect((await make(a.accessToken, { joinDate: '2026-02-28' })).r.status).toBe('applied');
  });

  it("student.create with another tenant's id is already_exists", async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const { id } = await make(b.accessToken);
    const r = await one(a.accessToken, 'student.create', { id, cardCode: code(), name: 'X' });
    expect(r).toMatchObject({ status: 'rejected', code: 'already_exists' });
  });

  it('deleting a student deactivates its codes and signs out family devices (R11)', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { id } = await make(a.accessToken);
    const codes = (await http().get(`/students/${id}/access-codes`).set(bearer(a.accessToken))).body as { parent: string };
    const red = await http().post('/family/redeem').send({ code: codes.parent, deviceName: 'Phone' });
    expect(red.status).toBe(200);
    const fam = { Authorization: `Family ${red.body.deviceToken}` };
    expect((await http().get('/family/me').set(fam)).status).toBe(200);
    expect(await one(a.accessToken, 'entity.delete', { entity: 'student', id })).toMatchObject({ status: 'applied' });
    expect((await http().get('/family/me').set(fam)).status).toBe(401);
    expect((await http().post('/family/redeem').send({ code: codes.parent, deviceName: 'P2' })).status).toBeGreaterThanOrEqual(400);
  });
});
