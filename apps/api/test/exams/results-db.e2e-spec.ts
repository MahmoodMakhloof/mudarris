import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { loadEnv } from '../../src/config/env';
import { examQuestionId, examResultId } from '../../src/exams/exam-ids';
import { ExamResults } from '../../src/exams/exam-results.service';
import { SyncWriter } from '../../src/sync/sync-writer';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { seedExam, seedGroup, seedQuestions } from '../support/exams';
import { cmd, postCommands, signupTeacher } from '../support/sync';

describe('exam results (DB)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let results: ExamResults;
  let writer: SyncWriter;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
    results = app.get(ExamResults);
    writer = app.get(SyncWriter);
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
  const lastSeq = async (tenantId: string) => Number((await tdb.owner.query('select last_seq from tenant_sync_state where tenant_id = $1', [tenantId])).rows[0]?.last_seq ?? 0);
  const code = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');

  async function setup() {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const students: string[] = [];
    for (let i = 0; i < 2; i++) {
      const id = randomUUID();
      expect(await one(a.accessToken, 'student.create', { id, cardCode: code(), name: 'S', groupId })).toMatchObject({ status: 'applied' });
      students.push(id);
    }
    const bank = await seedQuestions(app, a.accessToken, Array.from({ length: 4 }, () => ({})));
    const examId = await seedExam(app, a.accessToken, { groupId, questions: bank });
    const qids = bank.map((b) => examQuestionId(examId, b));
    for (const [i, s] of students.entries()) {
      const payload = {
        examId, studentId: s, attempt: 0, revision: 1, status: 'submitted', startedAt: '2026-12-10T09:00:00.000Z',
        answers: qids.map((questionId, k) => ({ questionId, selectedOption: k <= i + 1 ? 1 : 0 })),
      };
      expect(await one(a.accessToken, 'exam_result.submit', payload)).toMatchObject({ status: 'applied' });
    }
    return { a, examId, students, actor: { type: 'staff' as const, id: a.userId } };
  }

  it('recompute is idempotent: a second recompute adds no seq and returns before = after', async () => {
    const { a, examId, students, actor } = await setup();
    const id = examResultId(examId, students[0]);
    const seq = await lastSeq(a.tenantId);
    const first = (await writer.run(a.tenantId, (trx) => results.recompute(trx, a.tenantId, id, actor, 'test'))).result;
    expect(await lastSeq(a.tenantId)).toBe(seq);
    expect(first.before).toEqual(first.after);
    expect(first.after).toEqual({ score: '2.00', bonus: '0.00', effectiveScore: '2.00', totalMarks: '4.00', percentage: '50.00', rank: 2, essayState: 'none' });
    await writer.run(a.tenantId, (trx) => results.recompute(trx, a.tenantId, id, actor, 'test'));
    expect(await lastSeq(a.tenantId)).toBe(seq);
  });

  it('rerank with unchanged ranks returns [] and adds no seq; a changed rank returns exactly that id', async () => {
    const { a, examId, students } = await setup();
    const seq = await lastSeq(a.tenantId);
    expect((await writer.run(a.tenantId, (trx) => results.rerank(trx, a.tenantId, examId))).result).toEqual([]);
    expect(await lastSeq(a.tenantId)).toBe(seq);

    const id0 = examResultId(examId, students[0]);
    await tdb.owner.query('update exam_results set rank = 7 where id = $1', [id0]);
    const seq2 = await lastSeq(a.tenantId);
    expect((await writer.run(a.tenantId, (trx) => results.rerank(trx, a.tenantId, examId))).result).toEqual([id0]);
    expect(await lastSeq(a.tenantId)).toBe(seq2 + 1);
    expect((await tdb.owner.query('select rank from exam_results where id = $1', [id0])).rows).toEqual([{ rank: 2 }]);
  });

  it('recomputeExam returns only the changed results with before/after', async () => {
    const { a, examId, students, actor } = await setup();
    expect((await writer.run(a.tenantId, (trx) => results.recomputeExam(trx, a.tenantId, examId, actor, 'test'))).result).toEqual([]);
    // Cancel question 4 in the snapshot (as a regrade would): both students answered it wrong, so both gain a mark.
    await tdb.owner.query('update exam_questions set cancelled = true where exam_id = $1 and position = 3', [examId]);
    const changed = (await writer.run(a.tenantId, (trx) => results.recomputeExam(trx, a.tenantId, examId, actor, 'test'))).result;
    expect(changed).toHaveLength(2);
    expect(changed).toEqual(
      expect.arrayContaining([
        {
          studentId: students[0],
          before: { score: '2.00', bonus: '0.00', effectiveScore: '2.00', totalMarks: '4.00', percentage: '50.00', rank: 2, essayState: 'none' },
          after: { score: '3.00', bonus: '0.00', effectiveScore: '3.00', totalMarks: '4.00', percentage: '75.00', rank: 2, essayState: 'none' },
        },
        {
          studentId: students[1],
          before: { score: '3.00', bonus: '0.00', effectiveScore: '3.00', totalMarks: '4.00', percentage: '75.00', rank: 1, essayState: 'none' },
          after: { score: '4.00', bonus: '0.00', effectiveScore: '4.00', totalMarks: '4.00', percentage: '100.00', rank: 1, essayState: 'none' },
        },
      ]),
    );
    const seq = await lastSeq(a.tenantId);
    expect((await writer.run(a.tenantId, (trx) => results.recomputeExam(trx, a.tenantId, examId, actor, 'test'))).result).toEqual([]);
    expect(await lastSeq(a.tenantId)).toBe(seq);
  });
});
