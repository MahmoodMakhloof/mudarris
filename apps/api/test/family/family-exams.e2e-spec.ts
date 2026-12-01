import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { FAMILY_EXAMS_SOURCE, type FamilyExamResultSummary, type FamilyExamsSource } from '../../src/family/exams.source';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyGet, familyToken } from '../support/family';
import { signupTeacher } from '../support/sync';

const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
const EXAM_ID = '11111111-1111-4111-8111-111111111111';

const seen: { studentId: string; tenantId: string; scope: string }[] = [];
const row = (n: number, percent: number): FamilyExamResultSummary => ({
  examId: `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`,
  title: `Exam ${n}`,
  subject: 'math',
  examDate: '2026-11-01',
  status: 'graded',
  score: '17.00',
  totalMarks: '20.00',
  percent,
  submittedAt: new Date(Date.UTC(2026, 10, n)).toISOString(),
});
const rows = Array.from({ length: 12 }, (_, i) => row(12 - i, 80 + (12 - i))); // newest first
const testSource: FamilyExamsSource = {
  list: (_t, f, o) => {
    seen.push({ studentId: f.studentId, tenantId: f.tenantId, scope: f.scope });
    return Promise.resolve(rows.filter((r) => !o.before || (r.submittedAt as string) < o.before).slice(0, o.limit));
  },
  detail: (_t, _f, id) => Promise.resolve(id === EXAM_ID ? { ...rows[0], examId: id, answers: [], gradedPaperUrls: [] } : null),
  latest: () => Promise.resolve(rows[0]),
};

describe('GET /family/exams (default empty source)', () => {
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

  async function seed() {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = (await request(app.getHttpServer()).post('/students').set(bearer(a.accessToken)).send({ name: 'Omar' })).body as { id: string };
    return { a, s };
  }

  it('returns empty items and trend for both scopes', async () => {
    const { a, s } = await seed();
    for (const scope of ['parent', 'student'] as const) {
      const t = await familyToken(app, a.accessToken, s.id, scope);
      const r = await familyGet(app, t, '/family/exams').expect(200);
      expect(r.body).toEqual({ items: [], trend: [] });
    }
  });

  it('404s an unknown uuid and a malformed id with identical bodies', async () => {
    const { a, s } = await seed();
    const t = await familyToken(app, a.accessToken, s.id, 'parent');
    const u = await familyGet(app, t, '/family/exams/6f1b7a0e-3c1d-4f6a-9d58-0a4f6a1e2b3c').expect(404);
    const m = await familyGet(app, t, '/family/exams/not-a-uuid').expect(404);
    expect(u.body.error.code).toBe('not_found');
    expect(m.body.error.code).toBe('not_found');
    expect(m.body).toEqual(u.body);
  });

  it('rejects limit 0, 51 and unknown query keys with 400', async () => {
    const { a, s } = await seed();
    const t = await familyToken(app, a.accessToken, s.id, 'parent');
    for (const q of ['limit=0', 'limit=51', 'studentId=x', 'before=nope']) {
      const r = await familyGet(app, t, `/family/exams?${q}`).expect(400);
      expect(r.body.error.code).toBe('validation_failed');
    }
  });
});

describe('GET /family/exams (test source)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: FAMILY_EXAMS_SOURCE, value: testSource }] }));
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
    seen.length = 0;
  });

  it('passes the family context through; student scope sees marks; trend is last 10 graded, oldest first', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = (await request(app.getHttpServer()).post('/students').set(bearer(a.accessToken)).send({ name: 'Omar' })).body as { id: string };
    const t = await familyToken(app, a.accessToken, s.id, 'student');
    const r = await familyGet(app, t, '/family/exams?limit=3').expect(200);
    expect(r.body.items).toHaveLength(3);
    expect(r.body.items[0].score).toBe('17.00');
    expect(r.body.trend).toHaveLength(10);
    expect(r.body.trend[0].percent).toBe(83); // exam 3 (oldest of the newest ten)
    expect(r.body.trend[9].percent).toBe(92);
    expect(seen.every((x) => x.studentId === s.id && x.tenantId === a.tenantId && x.scope === 'student')).toBe(true);
    const d = await familyGet(app, t, `/family/exams/${EXAM_ID}`).expect(200);
    expect(d.body.examId).toBe(EXAM_ID);
    expect(d.body.gradedPaperUrls).toEqual([]);
  });
});
