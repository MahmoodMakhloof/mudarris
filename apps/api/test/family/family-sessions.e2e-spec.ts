import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { familyDays } from '../../src/family/views/sessions.view';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { deepKeys, familyGet, familyToken } from '../support/family';
import { cmd, postCommands, signupTeacher } from '../support/sync';

describe('family student / attendance / homework', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let nowMs = Date.parse('2026-12-01T10:00:00Z');

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: CLOCK, value: () => nowMs }] }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    nowMs = Date.parse('2026-12-01T10:00:00Z');
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const code = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');

  async function world(email: string, studentFields: object = {}) {
    const t = await signupTeacher(app, email);
    const studentId = randomUUID();
    const groupId = randomUUID();
    const r = await postCommands(app, t.accessToken, [
      cmd('group.create', {
        id: groupId, name: 'مجموعة السبت', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary',
        schedule: [{ day: 'saturday', time: '16:00', durationMinutes: 90, location: 'Hall A' }], pricePerMonth: '300.00', color: '#AABBCC', maxStudents: 20,
      }),
      cmd('student.create', {
        id: studentId, cardCode: code(), name: 'Omar', groupId, phone: '01011111111', parentName: 'Dad', parentPhone: '01022222222',
        notes: 'secret', customMonthlyFee: '99.00', discountType: 'custom', discountValue: '10.00', ...studentFields,
      }),
    ]);
    expect(r.body.results.map((x: { status: string }) => x.status)).toEqual(['applied', 'applied']);
    return { ...t, studentId, groupId };
  }
  async function mark(w: { tenantId: string; studentId: string; groupId: string; userId: string }, table: 'attendance' | 'homework', date: string, status: string, notes: string | null = null, studentId = w.studentId) {
    await tdb.owner.query(
      `insert into ${table} (id, tenant_id, student_id, group_id, date, status, marked_by, notes) values ($1,$2,$3,$4,$5,$6,$7,$8)`,
      [randomUUID(), w.tenantId, studentId, w.groupId, date, status, w.userId, notes],
    );
  }

  it('student view: whitelist only, no sensitive keys, group schedule', async () => {
    const w = await world('a@mail.com');
    for (const scope of ['parent', 'student'] as const) {
      const t = await familyToken(app, w.accessToken, w.studentId, scope);
      const r = await familyGet(app, t, '/family/student');
      expect(r.status).toBe(200);
      expect(r.body).toEqual({
        id: w.studentId, name: 'Omar', status: 'active', joinDate: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/),
        group: { id: w.groupId, name: 'مجموعة السبت', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', isOnline: false,
          schedule: [{ day: 'saturday', time: '16:00', durationMinutes: 90, location: 'Hall A' }] },
        privateSchedule: null,
      });
      const keys = deepKeys(r.body);
      for (const k of ['phone', 'parentPhone', 'parentName', 'discountType', 'customMonthlyFee', 'familyId', 'cardCode', 'notes', 'color', 'pricePerMonth', 'maxStudents']) expect(keys).not.toContain(k);
    }
  });

  it('deleted group -> group null; private student -> privateSchedule', async () => {
    const w = await world('a@mail.com', { isPrivate: true, privateSchedule: [{ day: 'monday', time: '10:00', durationMinutes: 60 }] });
    const t = await familyToken(app, w.accessToken, w.studentId, 'parent');
    let r = await familyGet(app, t, '/family/student');
    expect(r.body.group).not.toBeNull();
    expect(r.body.privateSchedule).toEqual([{ day: 'monday', time: '10:00', durationMinutes: 60 }]);
    await tdb.owner.query(`update groups set status = 'deleted' where id = $1`, [w.groupId]);
    r = await familyGet(app, t, '/family/student');
    expect(r.body.group).toBeNull();
  });

  it('attendance: notes only in parent scope; counts; newest first', async () => {
    const w = await world('a@mail.com');
    await mark(w, 'attendance', '2026-12-01', 'present', 'good');
    await mark(w, 'attendance', '2026-12-03', 'present');
    await mark(w, 'attendance', '2026-12-02', 'late', 'bus');
    await mark(w, 'attendance', '2026-12-04', 'absent');
    const p = await familyGet(app, await familyToken(app, w.accessToken, w.studentId, 'parent'), '/family/attendance');
    expect(p.body.month).toBe('2026-12');
    expect(p.body.today).toBe('2026-12-01');
    expect(p.body.counts).toEqual({ present: 2, late: 1, absent: 1 });
    expect(p.body.days.map((d: { date: string }) => d.date)).toEqual(['2026-12-04', '2026-12-03', '2026-12-02', '2026-12-01']);
    expect(p.body.days[2]).toEqual({ date: '2026-12-02', groupId: w.groupId, status: 'late', notes: 'bus', topic: null, homework: null });
    const s = await familyGet(app, await familyToken(app, w.accessToken, w.studentId, 'student'), '/family/attendance');
    expect(s.body.days).toHaveLength(4);
    for (const d of s.body.days) expect('notes' in d).toBe(false);
    expect(deepKeys(s.body)).not.toContain('marked_by');
    expect(deepKeys(s.body)).not.toContain('markedBy');
  });

  it('homework same shape; other student and other month excluded', async () => {
    const w = await world('a@mail.com');
    const other = randomUUID();
    await tdb.owner.query(`insert into students (id, tenant_id, name, card_code, group_id) values ($1,$2,'B',$3,$4)`, [other, w.tenantId, code(), w.groupId]);
    await mark(w, 'homework', '2026-12-02', 'done', 'n');
    await mark(w, 'homework', '2026-12-03', 'not_submitted');
    await mark(w, 'homework', '2026-11-30', 'late');
    await mark(w, 'homework', '2026-12-02', 'done', null, other);
    const r = await familyGet(app, await familyToken(app, w.accessToken, w.studentId, 'parent'), '/family/homework');
    expect(r.body.counts).toEqual({ done: 1, not_submitted: 1 });
    expect(r.body.days).toHaveLength(2);
  });

  /** What the teacher wrote about a class of the group; `newDate` for one held on another day. */
  async function log(w: { tenantId: string; groupId: string; userId: string }, date: string, topic: string | null, homework: string | null, newDate: string | null = null) {
    await tdb.owner.query(
      `insert into class_days (id, tenant_id, group_id, date, topic, homework, plan, new_date, new_time, updated_by)
       values ($1,$2,$3,$4,$5,$6,$7::text,$8,case when $7::text is null then null else '18:00' end,$9)`,
      [randomUUID(), w.tenantId, w.groupId, date, topic, homework, newDate && 'moved', newDate, w.userId],
    );
  }

  it('attendance with what the class was about, a moved one on the day it was held', async () => {
    const w = await world('a@mail.com');
    nowMs = Date.parse('2026-12-20T10:00:00Z');
    await log(w, '2026-12-05', 'المعادلات', 'صفحة 40');
    await log(w, '2026-12-12', 'الدوال', null, '2026-12-13');
    await mark(w, 'attendance', '2026-12-05', 'absent');
    await mark(w, 'attendance', '2026-12-13', 'present');
    await mark(w, 'attendance', '2026-12-19', 'present');
    for (const scope of ['parent', 'student'] as const) {
      const r = await familyGet(app, await familyToken(app, w.accessToken, w.studentId, scope), '/family/attendance');
      expect(r.body.days.map((d: { date: string; topic: string; homework: string }) => [d.date, d.topic, d.homework])).toEqual([
        ['2026-12-19', null, null],
        ['2026-12-13', 'الدوال', null],
        ['2026-12-05', 'المعادلات', 'صفحة 40'],
      ]);
    }
  });

  it('homework: each mark with what the class before asked for, and what is asked now', async () => {
    const w = await world('a@mail.com');
    nowMs = Date.parse('2026-12-10T10:00:00Z');
    const read = async (query = '') => (await familyGet(app, await familyToken(app, w.accessToken, w.studentId, 'student'), `/family/homework${query}`)).body;
    await log(w, '2026-11-28', null, 'صفحة 30');
    await log(w, '2026-12-05', 'المعادلات', 'صفحة 40');
    await mark(w, 'homework', '2026-12-01', 'done');
    await mark(w, 'homework', '2026-12-05', 'late');
    const now = await read();
    expect(now.days.map((d: { date: string; homework: string }) => [d.date, d.homework])).toEqual([
      ['2026-12-05', 'صفحة 30'],
      ['2026-12-01', 'صفحة 30'],
    ]);
    expect(now.due).toEqual({ date: '2026-12-05', homework: 'صفحة 40' });
    // Another month has no «now».
    expect((await read('?month=2026-11')).due).toBeNull();
    // Marked: nothing is asked until the next one is written.
    await mark(w, 'homework', '2026-12-08', 'done');
    expect((await read()).due).toBeNull();
    await log(w, '2026-12-08', null, 'صفحة 50');
    expect((await read()).due).toEqual({ date: '2026-12-08', homework: 'صفحة 50' });
    // Nobody marked it: two weeks later it is not «now» any more.
    nowMs = Date.parse('2026-12-23T10:00:00Z');
    expect((await read()).due).toBeNull();
  });

  it('the homework of the group he is in now, not of the one he left', async () => {
    const w = await world('a@mail.com');
    nowMs = Date.parse('2026-12-10T10:00:00Z');
    await log(w, '2026-12-05', null, 'صفحة 40');
    await tdb.owner.query('update students set group_id = null where id = $1', [w.studentId]);
    const t = await familyToken(app, w.accessToken, w.studentId, 'parent');
    expect((await familyGet(app, t, '/family/homework')).body.due).toBeNull();
  });

  it('month boundaries in tenant tz (Cairo)', async () => {
    const w = await world('a@mail.com');
    await mark(w, 'attendance', '2026-11-30', 'present');
    await mark(w, 'attendance', '2026-12-01', 'absent');
    nowMs = Date.parse('2026-11-30T22:30:00Z');
    const t = await familyToken(app, w.accessToken, w.studentId, 'parent');
    const cur = await familyGet(app, t, '/family/attendance');
    expect(cur.body.month).toBe('2026-12');
    expect(cur.body.days.map((d: { date: string }) => d.date)).toEqual(['2026-12-01']);
    const nov = await familyGet(app, t, '/family/attendance?month=2026-11');
    expect(nov.body.days.map((d: { date: string }) => d.date)).toEqual(['2026-11-30']);
    expect(nov.body.today).toBe('2026-12-01');
  });

  it('Dubai tenant is already in December at the same instant', async () => {
    const w = await world('a@mail.com');
    await tdb.owner.query(`update teacher_profiles set timezone = 'Asia/Dubai' where tenant_id = $1`, [w.tenantId]);
    nowMs = Date.parse('2026-11-30T20:30:00Z');
    const t = await familyToken(app, w.accessToken, w.studentId, 'parent');
    expect((await familyGet(app, t, '/family/attendance')).body.month).toBe('2026-12');
    const c = await world('c@mail.com');
    const tc = await familyToken(app, c.accessToken, c.studentId, 'parent');
    expect((await familyGet(app, tc, '/family/attendance')).body.month).toBe('2026-11');
  });

  it('month range and unknown query keys', async () => {
    const w = await world('a@mail.com');
    const t = await familyToken(app, w.accessToken, w.studentId, 'parent');
    for (const path of ['/family/attendance', '/family/homework']) {
      expect((await familyGet(app, t, `${path}?month=2019-12`)).status).toBe(400);
      expect((await familyGet(app, t, `${path}?month=2027-03`)).status).toBe(400);
      expect((await familyGet(app, t, `${path}?month=2027-02`)).status).toBe(200);
      expect((await familyGet(app, t, `${path}?month=2020-01`)).status).toBe(200);
      expect((await familyGet(app, t, `${path}?month=bad`)).status).toBe(400);
      expect((await familyGet(app, t, `${path}?studentId=${randomUUID()}`)).status).toBe(400);
    }
    expect((await familyGet(app, t, '/family/student?x=1')).status).toBe(400);
  });

  it('familyDays serializer (unit): scope notes and counts', () => {
    const rows = [
      { date: '2026-12-01', group_id: 'g', status: 'present' as const, notes: 'x' },
      { date: '2026-12-02', group_id: 'g', status: 'present' as const, notes: null },
    ];
    expect(familyDays(rows, 'student', '2026-12', '2026-12-02').days.every((d) => !('notes' in d))).toBe(true);
    expect(familyDays(rows, 'parent', '2026-12', '2026-12-02').days[1]).toHaveProperty('notes', 'x');
    expect(familyDays([], 'parent', '2026-12', '2026-12-02').counts).toEqual({});
  });
});
