import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { classDayId } from '../../src/sessions/session-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyGet, familyToken } from '../support/family';
import { cmd, postCommands, signupTeacher } from '../support/sync';

/** The tenant's calendar, as the commands see it (they read the database clock). */
const cairo = (offset = 0): string => new Date(Date.now() + offset * 86_400_000).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' });

describe('classes: what was taught, the homework in words, and changes of plan', () => {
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
  const code = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');

  async function world(email = 'a@mail.com') {
    const t = await signupTeacher(app, email);
    const groupId = randomUUID();
    const [studentId, other] = [randomUUID(), randomUUID()];
    await one(t.accessToken, 'group.create', { id: groupId, name: 'G', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' });
    for (const [id, name] of [[studentId, 'Omar'], [other, 'Mona']]) await one(t.accessToken, 'student.create', { id, cardCode: code(), name, groupId });
    return { ...t, groupId, studentId, other };
  }
  const rows = async (tenantId: string) =>
    (await tdb.owner.query("select to_char(date, 'YYYY-MM-DD') as date, topic, homework, plan, to_char(new_date, 'YYYY-MM-DD') as new_date, new_time, plan_note from class_days where tenant_id = $1 order by date", [tenantId])).rows;
  const told = async (studentId: string, kind: string) =>
    (await tdb.owner.query('select title, body from notifications where student_id = $1 and kind = $2 order by created_at, dedupe_key', [studentId, kind])).rows as { title: string; body: string }[];
  const http = () => request(app.getHttpServer());
  const feed = (token: string, after = 0) => http().get(`/sync/changes?after=${after}`).set({ Authorization: `Bearer ${token}` });

  it('the topic, the homework and the plan of one class are written apart and live in one row', async () => {
    const w = await world();
    const k = { groupId: w.groupId, date: cairo() };
    expect(await one(w.accessToken, 'class.log', { ...k, topic: ' المعادلات ' })).toMatchObject({ status: 'applied', entityId: classDayId(w.groupId, k.date) });
    expect(await one(w.accessToken, 'class.log', { ...k, homework: 'صفحة 40' })).toMatchObject({ status: 'applied' });
    expect(await one(w.accessToken, 'class.plan', { ...k, plan: 'moved', newDate: k.date, newTime: '20:00', note: 'اتأخرت' })).toMatchObject({ status: 'applied' });
    expect(await rows(w.tenantId)).toEqual([
      { date: k.date, topic: 'المعادلات', homework: 'صفحة 40', plan: 'moved', new_date: k.date, new_time: '20:00', plan_note: 'اتأخرت' },
    ]);
    // Only what is sent is written: a corrected homework leaves the rest.
    await one(w.accessToken, 'class.log', { ...k, homework: 'صفحة 41' });
    await one(w.accessToken, 'class.plan', { ...k, plan: null });
    expect(await rows(w.tenantId)).toEqual([{ date: k.date, topic: 'المعادلات', homework: 'صفحة 41', plan: null, new_date: null, new_time: null, plan_note: null }]);
    const upsert = (await feed(w.accessToken)).body.changes.filter((c: { entity: string }) => c.entity === 'class_days');
    expect(upsert).toEqual([
      expect.objectContaining({
        op: 'upsert',
        data: { id: classDayId(w.groupId, k.date), groupId: w.groupId, date: k.date, topic: 'المعادلات', homework: 'صفحة 41', plan: null, newDate: null, newTime: null, durationMinutes: null, note: null, updatedBy: w.userId },
      }),
    ]);
  });

  it('a row with nothing left to say is deleted', async () => {
    const w = await world();
    const k = { groupId: w.groupId, date: cairo() };
    await one(w.accessToken, 'class.log', { ...k, topic: 'x', homework: 'y' });
    await one(w.accessToken, 'class.log', { ...k, topic: null });
    expect(await rows(w.tenantId)).toHaveLength(1);
    expect(await one(w.accessToken, 'class.log', { ...k, homework: '  ' })).toMatchObject({ status: 'applied' });
    expect(await rows(w.tenantId)).toEqual([]);
    // Nothing there: still applied.
    expect(await one(w.accessToken, 'class.plan', { ...k, plan: null })).toMatchObject({ status: 'applied' });
  });

  it('refuses what makes no sense', async () => {
    const w = await world();
    const k = { groupId: w.groupId, date: cairo() };
    for (const [type, p] of [
      ['class.log', k],
      ['class.log', { ...k, topic: 'x'.repeat(201) }],
      ['class.log', { ...k, date: cairo(2), topic: 'x' }],
      ['class.plan', { ...k }],
      ['class.plan', { ...k, plan: 'moved', newTime: '18:00' }],
      ['class.plan', { ...k, plan: 'moved', newDate: cairo(1) }],
      ['class.plan', { ...k, plan: 'moved', newDate: cairo(1), newTime: '25:00' }],
      ['class.plan', { ...k, plan: 'moved', newDate: cairo(400), newTime: '18:00' }],
      ['class.plan', { ...k, plan: 'cancelled', newTime: '18:00' }],
      ['class.plan', { ...k, plan: 'extra' }],
      ['class.plan', { ...k, plan: 'extra', newTime: '18:00', newDate: cairo(1) }],
      ['class.plan', { ...k, plan: null, note: 'x' }],
      ['class.plan', { ...k, date: cairo(400), plan: 'cancelled' }],
    ] as const) {
      expect([type, p, (await one(w.accessToken, type, p)).code]).toEqual([type, p, 'validation_failed']);
    }
    expect((await one(w.accessToken, 'class.log', { ...k, groupId: randomUUID(), topic: 'x' })).code).toBe('not_found');
    expect(await rows(w.tenantId)).toEqual([]);
  });

  it('another teacher neither sees nor writes it', async () => {
    const w = await world();
    const u = await signupTeacher(app, 'b@mail.com');
    const k = { groupId: w.groupId, date: cairo() };
    await one(w.accessToken, 'class.log', { ...k, topic: 'x' });
    expect((await one(u.accessToken, 'class.log', { ...k, topic: 'y' })).code).toBe('not_found');
    expect((await feed(u.accessToken)).body.changes.some((c: { entity: string }) => c.entity === 'class_days')).toBe(false);
    expect((await rows(w.tenantId))[0].topic).toBe('x');
  });

  it('the homework is told once to every family of the group, not for an old class', async () => {
    const w = await world();
    const k = { groupId: w.groupId, date: cairo() };
    await one(w.accessToken, 'class.log', { ...k, topic: 'المعادلات' });
    expect(await told(w.studentId, 'homework_set')).toEqual([]);
    await one(w.accessToken, 'class.log', { ...k, homework: 'صفحة 40' });
    await one(w.accessToken, 'class.log', { ...k, homework: 'صفحة 41' });
    for (const s of [w.studentId, w.other]) {
      const n = await told(s, 'homework_set');
      expect(n).toHaveLength(1);
      expect(n[0].body).toContain('صفحة 40');
    }
    await one(w.accessToken, 'class.log', { groupId: w.groupId, date: cairo(-3), homework: 'قديم' });
    expect(await told(w.studentId, 'homework_set')).toHaveLength(1);
  });

  it('a change is told when it is news: twice the same is one, back and off again are said', async () => {
    const w = await world();
    const k = { groupId: w.groupId, date: cairo(3) };
    // Nothing changed: nothing to say.
    await one(w.accessToken, 'class.plan', { ...k, plan: null });
    await one(w.accessToken, 'class.plan', { ...k, plan: 'cancelled' });
    await one(w.accessToken, 'class.plan', { ...k, plan: 'cancelled', note: 'نفس الكلام' });
    await one(w.accessToken, 'class.plan', { ...k, plan: null });
    await one(w.accessToken, 'class.plan', { ...k, plan: 'cancelled' });
    await one(w.accessToken, 'class.plan', { ...k, plan: 'moved', newDate: cairo(4), newTime: '18:30' });
    await one(w.accessToken, 'class.plan', { ...k, plan: 'moved', newDate: cairo(4), newTime: '19:00' });
    expect((await told(w.studentId, 'class_change')).map((n) => n.title)).toEqual([
      'حصة اتلغت',
      'الحصة في ميعادها',
      'حصة اتلغت',
      'ميعاد حصة اتغيّر',
      'ميعاد حصة اتغيّر',
    ]);
    // A class that is over is history, not news.
    await one(w.accessToken, 'class.plan', { groupId: w.groupId, date: cairo(-1), plan: 'cancelled' });
    expect(await told(w.studentId, 'class_change')).toHaveLength(5);
    // But one moved from yesterday to tomorrow is.
    await one(w.accessToken, 'class.plan', { groupId: w.groupId, date: cairo(-1), plan: 'moved', newDate: cairo(1), newTime: '18:00' });
    expect(await told(w.studentId, 'class_change')).toHaveLength(6);
  });

  it('the family app: the changes ahead, the last class, and the month', async () => {
    const w = await world();
    const parent = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const student = await familyToken(app, w.accessToken, w.studentId, 'student');
    const empty = (await familyGet(app, parent, '/family/home')).body;
    expect([empty.classChanges, empty.lastClass]).toEqual([[], null]);

    await one(w.accessToken, 'class.log', { groupId: w.groupId, date: cairo(-2), topic: 'الأولى', homework: 'واجب 1' });
    await one(w.accessToken, 'class.log', { groupId: w.groupId, date: cairo(), topic: 'التانية' });
    await one(w.accessToken, 'class.plan', { groupId: w.groupId, date: cairo(3), plan: 'cancelled', note: 'إجازة' });
    await one(w.accessToken, 'class.plan', { groupId: w.groupId, date: cairo(-1), plan: 'moved', newDate: cairo(1), newTime: '18:00' });
    await one(w.accessToken, 'class.plan', { groupId: w.groupId, date: cairo(40), plan: 'cancelled' });
    // Another group's class is not theirs.
    const g2 = randomUUID();
    await one(w.accessToken, 'group.create', { id: g2, name: 'G2', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary' });
    await one(w.accessToken, 'class.log', { groupId: g2, date: cairo(), topic: 'مجموعة تانية' });

    for (const token of [parent, student]) {
      const home = (await familyGet(app, token, '/family/home')).body;
      expect(home.lastClass).toEqual({ date: cairo(), topic: 'التانية', homework: null });
      expect(home.classChanges).toEqual([
        { date: cairo(-1), plan: 'moved', newDate: cairo(1), newTime: '18:00', durationMinutes: null, note: null },
        { date: cairo(3), plan: 'cancelled', newDate: null, newTime: null, durationMinutes: null, note: 'إجازة' },
      ]);
      const month = (await familyGet(app, token, `/family/classes?month=${cairo().slice(0, 7)}`)).body;
      expect(JSON.stringify(month)).toContain('التانية');
      expect(JSON.stringify(month)).not.toContain('مجموعة تانية');
      expect(JSON.stringify(month)).not.toContain(w.userId);
      expect(month.days.map((d: { date: string }) => d.date)).toEqual([...month.days.map((d: { date: string }) => d.date)].sort().reverse());
    }
  });

  it('writing the log needs mark_homework, changing the plan edit_groups', async () => {
    const w = await world();
    const k = { groupId: w.groupId, date: cairo() };
    const made = await http().post('/staff').set({ Authorization: `Bearer ${w.accessToken}` }).send({ email: 'as@mail.com', displayName: 'A', role: 'assistant', permissions: ['view_groups', 'mark_homework'] });
    const l = await http().post('/auth/login').send({ email: 'as@mail.com', password: made.body.initialPassword });
    await http().post('/auth/change-password').set({ Authorization: `Bearer ${l.body.accessToken}` }).send({ currentPassword: made.body.initialPassword, newPassword: 'newsecret123', refreshToken: l.body.refreshToken }).expect(204);
    const token = (await http().post('/auth/refresh').send({ refreshToken: l.body.refreshToken })).body.accessToken as string;
    expect(await one(token, 'class.log', { ...k, topic: 'x' })).toMatchObject({ status: 'applied' });
    expect((await one(token, 'class.plan', { ...k, plan: 'cancelled' })).code).toBe('forbidden');
  });
});
