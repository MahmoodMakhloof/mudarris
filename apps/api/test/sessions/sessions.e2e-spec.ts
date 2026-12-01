import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { sessionRowId } from '../../src/sessions/session-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher } from '../support/sync';

describe('attendance and homework via commands', () => {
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
  const feed = async (token: string, after = 0) => (await http().get(`/sync/changes?after=${after}`).set(bearer(token))).body;
  const code = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');
  const DATE = '2026-12-01';

  async function world(email: string) {
    const t = await signupTeacher(app, email);
    const studentId = randomUUID();
    const groupId = randomUUID();
    await one(t.accessToken, 'group.create', { id: groupId, name: 'G', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' });
    await one(t.accessToken, 'student.create', { id: studentId, cardCode: code(), name: 'Omar', groupId });
    return { ...t, studentId, groupId };
  }

  async function assistant(owner: string, permissions: string[]) {
    const created = await http().post('/staff').set(bearer(owner)).send({ email: 'as@mail.com', displayName: 'A', role: 'assistant', permissions });
    expect(created.status).toBe(201);
    const initial = created.body.initialPassword;
    const l = await http().post('/auth/login').send({ email: 'as@mail.com', password: initial });
    await http().post('/auth/change-password').set(bearer(l.body.accessToken)).send({ currentPassword: initial, newPassword: 'newsecret123', refreshToken: l.body.refreshToken }).expect(204);
    return (await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken })).body.accessToken as string;
  }

  it('two devices marking the same key converge on one natural-key row (last arrival wins)', async () => {
    const w = await world('a@mail.com');
    const before = (await feed(w.accessToken)).next;
    const k = { studentId: w.studentId, groupId: w.groupId, date: DATE };
    expect(await one(w.accessToken, 'attendance.mark', { ...k, status: 'present' })).toMatchObject({ status: 'applied' });
    expect(await one(w.accessToken, 'attendance.mark', { ...k, status: 'late', notes: 'bus' })).toMatchObject({ status: 'applied' });
    const rows = await tdb.owner.query('select id, status, notes, marked_by, to_char(date, \'YYYY-MM-DD\') as d from attendance where tenant_id = $1', [w.tenantId]);
    const id = sessionRowId('attendance', w.studentId, w.groupId, DATE);
    expect(rows.rows).toEqual([{ id, status: 'late', notes: 'bus', marked_by: w.userId, d: DATE }]);
    const entries = (await feed(w.accessToken, before)).changes.filter((c: { entity: string }) => c.entity === 'attendance');
    expect(entries).toHaveLength(1);
    expect(entries[0]).toMatchObject({ id, op: 'upsert', data: { id, studentId: w.studentId, groupId: w.groupId, date: DATE, status: 'late' } });
  });

  it('attendance.clear tombstones; clearing again is applied', async () => {
    const w = await world('a@mail.com');
    const k = { studentId: w.studentId, groupId: w.groupId, date: DATE };
    await one(w.accessToken, 'attendance.mark', { ...k, status: 'present' });
    const mid = (await feed(w.accessToken)).next;
    expect(await one(w.accessToken, 'attendance.clear', k)).toMatchObject({ status: 'applied' });
    const id = sessionRowId('attendance', w.studentId, w.groupId, DATE);
    const after = await feed(w.accessToken, mid);
    expect(after.changes.find((c: { id: string }) => c.id === id)).toMatchObject({ entity: 'attendance', op: 'delete', data: null });
    const head = after.next;
    expect(await one(w.accessToken, 'attendance.clear', k)).toMatchObject({ status: 'applied' });
    expect((await feed(w.accessToken)).next).toBe(head);
  });

  it('validates dates: impossible and more than a day ahead', async () => {
    const w = await world('a@mail.com');
    const k = { studentId: w.studentId, groupId: w.groupId };
    expect(await one(w.accessToken, 'attendance.mark', { ...k, date: '2026-02-30', status: 'present' })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    const far = new Date(Date.now() + 3 * 86400_000).toISOString().slice(0, 10);
    expect(await one(w.accessToken, 'attendance.mark', { ...k, date: far, status: 'present' })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    const tomorrow = new Date(Date.now() + 86400_000).toISOString().slice(0, 10);
    expect(await one(w.accessToken, 'attendance.mark', { ...k, date: tomorrow, status: 'present' })).toMatchObject({ status: 'applied' });
  });

  it("the 'at most tomorrow' bound follows the tenant time zone (Kiritimati UTC+14 vs Pago Pago UTC-11)", async () => {
    const w = await world('a@mail.com');
    const k = { studentId: w.studentId, groupId: w.groupId };
    const tomorrowIn = async (tz: string) =>
      (await tdb.owner.query("select to_char((now() at time zone $1)::date + 1, 'YYYY-MM-DD') as d", [tz])).rows[0].d as string;
    const setZone = async (timezone: string) =>
      expect(await one(w.accessToken, 'profile.patch', { fields: { timezone } })).toMatchObject({ status: 'applied' });
    // Kiritimati's date is always 1 or 2 days ahead of Pago Pago's (25 h apart), so its "tomorrow"
    // is always beyond Pago Pago's: rejected there, accepted once the tenant is in Kiritimati.
    for (let attempt = 0; ; attempt++) {
      const kiriTomorrow = await tomorrowIn('Pacific/Kiritimati');
      await setZone('Pacific/Pago_Pago');
      const there = await one(w.accessToken, 'attendance.mark', { ...k, date: kiriTomorrow, status: 'present' });
      await setZone('Pacific/Kiritimati');
      const here = await one(w.accessToken, 'attendance.mark', { ...k, date: kiriTomorrow, status: 'present' });
      if ((await tomorrowIn('Pacific/Kiritimati')) !== kiriTomorrow && attempt === 0) continue; // crossed midnight mid-test
      expect(there).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      expect(here).toMatchObject({ status: 'applied' });
      break;
    }
  });

  it('cross-tenant student is not_found, identical to a random id, and changes nothing in B', async () => {
    const a = await world('a@mail.com');
    const b = await world('b@mail.com');
    const seq = (await feed(b.accessToken)).next;
    const strip = (r: object) => JSON.stringify({ ...r, commandId: undefined });
    const cross = await one(a.accessToken, 'attendance.mark', { studentId: b.studentId, groupId: a.groupId, date: DATE, status: 'present' });
    const rnd = await one(a.accessToken, 'attendance.mark', { studentId: randomUUID(), groupId: a.groupId, date: DATE, status: 'present' });
    expect(cross).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect(strip(cross)).toBe(strip(rnd));
    expect(await one(a.accessToken, 'attendance.mark', { studentId: a.studentId, groupId: b.groupId, date: DATE, status: 'present' })).toMatchObject({ code: 'not_found' });
    expect((await tdb.owner.query('select 1 from attendance where tenant_id = $1', [b.tenantId])).rowCount).toBe(0);
    expect((await feed(b.accessToken)).next).toBe(seq);
  });

  it('accepts marks for a soft-deleted student and an archived group', async () => {
    const w = await world('a@mail.com');
    await one(w.accessToken, 'entity.delete', { entity: 'student', id: w.studentId });
    await one(w.accessToken, 'group.patch', { id: w.groupId, fields: { name: 'G2' } });
    await tdb.owner.query("update groups set status = 'archived' where id = $1", [w.groupId]);
    expect(await one(w.accessToken, 'attendance.mark', { studentId: w.studentId, groupId: w.groupId, date: DATE, status: 'absent' })).toMatchObject({ status: 'applied' });
  });

  it('homework statuses: not_submitted accepted, excused rejected; clear works', async () => {
    const w = await world('a@mail.com');
    const k = { studentId: w.studentId, groupId: w.groupId, date: DATE };
    expect(await one(w.accessToken, 'homework.mark', { ...k, status: 'not_submitted' })).toMatchObject({ status: 'applied' });
    expect(await one(w.accessToken, 'homework.mark', { ...k, status: 'excused' })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(w.accessToken, 'attendance.mark', { ...k, status: 'not_submitted' })).toMatchObject({ code: 'validation_failed' });
    expect(await one(w.accessToken, 'homework.clear', k)).toMatchObject({ status: 'applied' });
    expect((await tdb.owner.query('select 1 from homework where tenant_id = $1', [w.tenantId])).rowCount).toBe(0);
  });

  it('assistant with only mark_homework: attendance forbidden, homework applied', async () => {
    const w = await world('a@mail.com');
    const tok = await assistant(w.accessToken, ['mark_homework']);
    const k = { studentId: w.studentId, groupId: w.groupId, date: DATE };
    expect(await one(tok, 'attendance.mark', { ...k, status: 'present' })).toMatchObject({ status: 'rejected', code: 'forbidden' });
    expect(await one(tok, 'homework.mark', { ...k, status: 'done' })).toMatchObject({ status: 'applied' });
  });

  it('uppercase ids normalise: clear with uppercase removes a lowercase-marked row; blank notes stored null', async () => {
    const w = await world('a@mail.com');
    const k = { studentId: w.studentId, groupId: w.groupId, date: DATE };
    await one(w.accessToken, 'attendance.mark', { ...k, status: 'present', notes: '  ' });
    expect((await tdb.owner.query('select notes from attendance where tenant_id = $1', [w.tenantId])).rows).toEqual([{ notes: null }]);
    const up = { studentId: w.studentId.toUpperCase(), groupId: w.groupId.toUpperCase(), date: DATE };
    expect(await one(w.accessToken, 'attendance.clear', up)).toMatchObject({ status: 'applied', entityId: sessionRowId('attendance', w.studentId, w.groupId, DATE) });
    expect((await tdb.owner.query('select 1 from attendance where tenant_id = $1', [w.tenantId])).rowCount).toBe(0);
    expect(await one(w.accessToken, 'student.patch', { id: w.studentId.toUpperCase(), fields: { name: 'Upper' } })).toMatchObject({ status: 'applied' });
    expect((await tdb.owner.query('select name from students where id = $1', [w.studentId])).rows[0].name).toBe('Upper');
  });
});
