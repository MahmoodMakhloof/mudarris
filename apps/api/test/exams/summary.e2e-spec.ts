import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { examQuestionId } from '../../src/exams/exam-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { mcqSpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const CARD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD_ALPHABET[Math.floor(Math.random() * CARD_ALPHABET.length)]).join('');

/** GET /exams/:id/results/summary (view_results). */
describe('exam results summary', () => {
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

  const one = async (token: string, type: string, payload: object) => {
    const r = (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
    expect(r).toMatchObject({ status: 'applied' });
    return r;
  };
  const student = async (token: string, groupId: string | null) => {
    const id = randomUUID();
    await one(token, 'student.create', { id, cardCode: cardCode(), name: 'S', ...(groupId ? { groupId } : {}) });
    return id;
  };
  const summary = (token: string, examId: string) =>
    request(app.getHttpServer()).get(`/exams/${examId}/results/summary`).set({ Authorization: `Bearer ${token}` });

  /** 10 one-mark MCQs (key 1). Group of 4 (A, B, C, E); D is in no group (off-roster). */
  async function scenario() {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const [sa, sb, sc, se] = [
      await student(a.accessToken, groupId),
      await student(a.accessToken, groupId),
      await student(a.accessToken, groupId),
      await student(a.accessToken, groupId),
    ];
    const sd = await student(a.accessToken, null);
    const bank = await seedQuestions(app, a.accessToken, Array.from({ length: 10 }, () => mcqSpec()));
    const examId = await seedExam(app, a.accessToken, { groupId, questions: bank, status: 'finished' });
    const q = bank.map((b) => examQuestionId(examId, b));
    const answers = (right: number) => q.map((questionId, i) => ({ questionId, selectedOption: i < right ? 1 : 3 }));
    const submit = (studentId: string, status: string, right: number) =>
      one(a.accessToken, 'exam_result.submit', {
        examId, studentId, attempt: 0, revision: 1, status, answers: answers(right),
        startedAt: '2026-12-10T09:00:00.000Z', submittedAt: '2026-12-10T09:30:00.000Z',
      });
    await submit(sa, 'submitted', 9);
    await submit(sb, 'submitted', 8);
    await submit(sc, 'blocked', 5);
    await submit(sd, 'submitted', 7);
    return { a, groupId, examId, sa, sb, sc, sd, se };
  }

  it('counts, statistics and ranking (participants = the group when the list is empty)', async () => {
    const { a, examId, sa, sb, sc, sd } = await scenario();
    const r = await summary(a.accessToken, examId);
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({
      examId,
      participants: 4,
      absent: 1,
      inProgress: 0,
      submitted: 3,
      timedOut: 0,
      blocked: 1,
      pendingEssays: 0,
      average: '80.00',
      highest: '90.00',
      lowest: '70.00',
    });
    expect(r.body.ranking.map((x: { studentId: string }) => x.studentId)).toEqual([sa, sb, sd, sc]);
    expect(r.body.ranking[0]).toEqual({
      studentId: sa, rank: 1, effectiveScore: '9.00', totalMarks: '10.00', percentage: '90.00', status: 'submitted', essayState: 'none', offRoster: false,
    });
    expect(r.body.ranking[2]).toMatchObject({ studentId: sd, rank: 3, percentage: '70.00', offRoster: true });
    expect(r.body.ranking[3]).toMatchObject({ studentId: sc, rank: null, status: 'blocked' });
  });

  it('an explicit participant list replaces the group; no rankable result → null statistics', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const s1 = await student(a.accessToken, groupId);
    const s2 = await student(a.accessToken, groupId);
    const bank = await seedQuestions(app, a.accessToken, [mcqSpec()]);
    const examId = await seedExam(app, a.accessToken, { groupId, questions: bank, status: 'running', settings: { participantStudentIds: [s1] } });
    await one(a.accessToken, 'exam_result.submit', {
      examId, studentId: s2, attempt: 0, revision: 1, status: 'in_progress', answers: [], startedAt: '2026-12-10T09:00:00.000Z',
    });
    const r = await summary(a.accessToken, examId);
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({ participants: 1, absent: 1, inProgress: 1, submitted: 0, average: null, highest: null, lowest: null });
    // offRoster is the stored flag: a member of the exam's group is never off-roster, listed or not.
    expect(r.body.ranking).toEqual([expect.objectContaining({ studentId: s2, rank: null, status: 'in_progress', offRoster: false })]);
  });

  it('403 without view_results; 404 for a tenant-B exam, byte-identical to a random uuid', async () => {
    const { a, examId } = await scenario();
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant', permissions: ['view_exams'] });
    const f = await summary(assistant, examId);
    expect(f.status).toBe(403);
    const b = await signupTeacher(app, 'b@mail.com');
    const cross = await summary(b.accessToken, examId);
    const random = await summary(b.accessToken, randomUUID());
    expect(cross.status).toBe(404);
    expect(cross.body.error.code).toBe('not_found');
    expect(cross.text).toBe(random.text);
    expect((await summary(b.accessToken, 'not-a-uuid')).status).toBe(404);
  });
});
