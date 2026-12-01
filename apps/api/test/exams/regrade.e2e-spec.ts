import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import type { Kysely } from 'kysely';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { KYSELY } from '../../src/db/kysely';
import type { DB } from '../../src/db/schema';
import { ExamFamilyReads } from '../../src/exams/exam-family-reads.service';
import { examQuestionId, examResultId } from '../../src/exams/exam-ids';
import { MemoryObjectStore } from '../../src/storage/memory-object-store';
import { OBJECT_STORE } from '../../src/storage/object-store';
import { withTenant } from '../../src/tenancy/with-tenant';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, familyResultIds, feedAll, mcqSpec, numericSpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const CARD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD_ALPHABET[Math.floor(Math.random() * CARD_ALPHABET.length)]).join('');

/** exam.regrade: answer-key fixes and cancelled questions (Review Focus 4, T5-m3, T7-m2). */
describe('exam.regrade', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let db: Kysely<DB>;
  let reads: ExamFamilyReads;
  const store = new MemoryObjectStore(() => Date.now());

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: OBJECT_STORE, value: store }] }));
    redis = new Redis(loadEnv().REDIS_URL);
    db = app.get(KYSELY);
    reads = app.get(ExamFamilyReads);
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
  const count = async (q: string, args: unknown[] = []) => (await tdb.owner.query(`select count(*)::int as n from ${q}`, args)).rows[0].n as number;
  const student = async (token: string, groupId: string) => {
    const id = randomUUID();
    const r = await one(token, 'student.create', { id, cardCode: cardCode(), name: 'S', groupId });
    if (r.status !== 'applied') throw new Error(JSON.stringify(r));
    return id;
  };
  const feed = async (token: string, after: number) => {
    const r = await request(app.getHttpServer()).get(`/sync/changes?after=${after}&limit=1000`).set({ Authorization: `Bearer ${token}` });
    expect(r.status).toBe(200);
    return r.body as { changes: { entity: string; id: string; data: Record<string, unknown> }[]; next: number };
  };
  const head = async (token: string) => (await feedAll(app, token)).next;
  const row = async (token: string, entity: string, id: string) => (await feedAll(app, token)).changes.filter((c) => c.entity === entity && c.id === id).pop()?.data;
  const submit = (examId: string, studentId: string, answers: object[]) => ({
    examId, studentId, attempt: 0, revision: 1, status: 'submitted', answers, startedAt: '2026-12-10T09:00:00.000Z', submittedAt: '2026-12-10T09:30:00.000Z',
  });
  const file = async (token: string, examId: string, set: 'questions' | 'essays') => {
    const r = await request(app.getHttpServer()).get(`/exams/${examId}/${set}-url`).set({ Authorization: `Bearer ${token}` });
    expect(r.status).toBe(200);
    const body = await store.fetch(r.body.url, { method: 'GET' });
    expect(body.status).toBe(200);
    return { hash: r.body.hash as string, json: JSON.parse(body.body!.toString('utf8')) };
  };
  const family = <T>(tenantId: string, fn: (trx: Parameters<Parameters<typeof withTenant>[2]>[0]) => Promise<T>) => withTenant(db, tenantId, fn);

  describe('Review Focus 4: rank and percentage recomputation', () => {
    /**
     * 10 one-mark MCQs (key 1, Q5 key 0). A misses Q1 → 9; B misses Q1, Q2 → 8; C misses Q3 and picks 2 on Q5 → 8.
     */
    async function scenario() {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const [sa, sb, sc] = [await student(a.accessToken, groupId), await student(a.accessToken, groupId), await student(a.accessToken, groupId)];
      const bank = await seedQuestions(app, a.accessToken, Array.from({ length: 10 }, (_, i) => mcqSpec(i === 4 ? { correctOptions: [0] } : {})));
      const examId = await seedExam(app, a.accessToken, { groupId, questions: bank, status: 'finished' });
      const q = bank.map((b) => examQuestionId(examId, b));
      const answers = (wrong: number[], q5: number) => q.map((questionId, i) => ({ questionId, selectedOption: i === 4 ? q5 : wrong.includes(i) ? 3 : 1 }));
      for (const [sid, ans] of [[sa, answers([0], 0)], [sb, answers([0, 1], 0)], [sc, answers([2], 2)]] as const) {
        expect(await one(a.accessToken, 'exam_result.submit', submit(examId, sid, [...ans]))).toMatchObject({ status: 'applied' });
      }
      return { a, examId, q5: q[4], sa, sb, sc, ids: [sa, sb, sc].map((s) => examResultId(examId, s)) };
    }
    const grades = async (token: string, ids: string[]) => {
      const { changes } = await feedAll(app, token);
      return ids.map((id) => {
        const d = changes.filter((c) => c.entity === 'exam_results' && c.id === id).pop()!.data!;
        return [d.percentage, d.rank];
      });
    };

    it('set_key, cancel, an identical repeat and set_bonus', async () => {
      const { a, examId, q5, sa, sb, sc, ids } = await scenario();
      expect(await grades(a.accessToken, ids)).toEqual([['90.00', 1], ['80.00', 2], ['80.00', 2]]);
      const hashBefore = (await row(a.accessToken, 'exams', examId))!.questionsHash;

      // set_key [2]: A 80 rank 2, B 70 rank 3, C 90 rank 1; exactly three exam_results feed rows.
      const h = await head(a.accessToken);
      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: q5, action: 'set_key', correctOptions: [2] })).toMatchObject({ status: 'applied', entityId: examId });
      expect(await grades(a.accessToken, ids)).toEqual([['80.00', 2], ['70.00', 3], ['90.00', 1]]);
      const after = (await feed(a.accessToken, h)).changes;
      expect(after.filter((c) => c.entity === 'exam_results').map((c) => c.id).sort()).toEqual([...ids].sort());
      const audit = await tdb.owner.query("select entity, entity_id, data from audit_log where action = 'exam.regraded'");
      expect(audit.rows).toHaveLength(1);
      expect(audit.rows[0]).toMatchObject({ entity: 'exam', entity_id: examId });
      expect(audit.rows[0].data).toMatchObject({ questionId: q5, action: 'set_key' });
      const changes = audit.rows[0].data.changes as { studentId: string; before: Record<string, unknown>; after: Record<string, unknown> }[];
      expect(changes).toHaveLength(3);
      const byStudent = new Map(changes.map((c) => [c.studentId, c]));
      expect(byStudent.get(sa)).toMatchObject({ before: { percentage: '90.00', rank: 1 }, after: { score: '8.00', percentage: '80.00', rank: 2 } });
      expect(byStudent.get(sb)).toMatchObject({ before: { percentage: '80.00', rank: 2 }, after: { percentage: '70.00', rank: 3 } });
      expect(byStudent.get(sc)).toMatchObject({ before: { percentage: '80.00', rank: 2 }, after: { percentage: '90.00', rank: 1 } });

      // The device refetches: a new questionsHash, and the file shows the new key.
      const examAfter = (await row(a.accessToken, 'exams', examId))!;
      expect(examAfter.questionsHash).toMatch(/^[0-9a-f]{64}$/);
      expect(examAfter.questionsHash).not.toBe(hashBefore);
      const f = await file(a.accessToken, examId, 'questions');
      expect(f.hash).toBe(examAfter.questionsHash);
      expect(f.json.questions.find((x: { id: string }) => x.id === q5)).toMatchObject({ correctOptions: [2], cancelled: false });

      // cancel: everyone earns Q5 → A 90, B 80, C 90 → ranks 1, 3, 1.
      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: q5, action: 'cancel' })).toMatchObject({ status: 'applied' });
      expect(await grades(a.accessToken, ids)).toEqual([['90.00', 1], ['80.00', 3], ['90.00', 1]]);
      expect((await file(a.accessToken, examId, 'questions')).json.questions.find((x: { id: string }) => x.id === q5)).toMatchObject({ cancelled: true });

      // An identical repeat: no seq, no audit, no hash change.
      const seq = await lastSeq(a.tenantId);
      const audits = await count('audit_log');
      const hash = (await row(a.accessToken, 'exams', examId))!.questionsHash;
      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: q5, action: 'cancel' })).toMatchObject({ status: 'applied', entityId: examId });
      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: q5, action: 'set_key', correctOptions: [2] })).toMatchObject({ status: 'applied' });
      expect(await lastSeq(a.tenantId)).toBe(seq);
      expect(await count('audit_log')).toBe(audits);
      expect((await row(a.accessToken, 'exams', examId))!.questionsHash).toBe(hash);

      // set_bonus B "3.00" → effective 10.00 (capped), 100.00, rank 1.
      expect(await one(a.accessToken, 'exam_result.set_bonus', { examId, studentId: sb, bonus: '3.00' })).toMatchObject({ status: 'applied', data: { effectiveScore: '10.00', percentage: '100.00' } });
      expect(await grades(a.accessToken, ids)).toEqual([['90.00', 2], ['100.00', 1], ['90.00', 2]]);

      // restore brings the corrected key back.
      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: q5, action: 'restore' })).toMatchObject({ status: 'applied' });
      expect(await grades(a.accessToken, ids)).toEqual([['80.00', 3], ['100.00', 1], ['90.00', 2]]);
    });

    it('validation, not_found, a deleted exam and permissions', async () => {
      const { a, examId, q5 } = await scenario();
      const r = (p: object) => one(a.accessToken, 'exam.regrade', { examId, questionId: q5, ...p });
      for (const bad of [
        { action: 'set_key' },
        { action: 'set_key', correctOptions: [2], acceptedAnswers: ['1'] },
        { action: 'set_key', acceptedAnswers: ['1'] },
        { action: 'set_key', correctOptions: [4] },
        { action: 'set_key', correctOptions: [1, 1] },
        { action: 'set_key', correctOptions: [] },
        { action: 'cancel', correctOptions: [1] },
        { action: 'nope' },
        { action: 'cancel', extra: 1 },
        { action: 'cancel', questionId: 'x' },
      ]) {
        expect(await r(bad)).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      }
      expect(await r({ action: 'cancel', questionId: randomUUID() })).toMatchObject({ status: 'rejected', code: 'not_found' });
      expect(await r({ action: 'cancel', examId: randomUUID() })).toMatchObject({ status: 'rejected', code: 'not_found' });

      const grader = await staffSession(app, a.accessToken, { email: 'g@mail.com', role: 'assistant', permissions: ['grade_exams'] });
      expect(await one(grader, 'exam.regrade', { examId, questionId: q5, action: 'cancel' })).toMatchObject({ status: 'rejected', code: 'forbidden' });

      // Another tenant's exam is not_found.
      const b = await signupTeacher(app, 'b@mail.com');
      expect(await one(b.accessToken, 'exam.regrade', { examId, questionId: q5, action: 'cancel' })).toMatchObject({ status: 'rejected', code: 'not_found' });

      expect(await one(a.accessToken, 'entity.delete', { entity: 'exam', id: examId })).toMatchObject({ status: 'applied' });
      expect(await r({ action: 'cancel' })).toMatchObject({ status: 'rejected', code: 'entity_deleted' });
    });
  });

  it('numeric set_key; an essay or a type mismatch is validation_failed', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const sid = await student(a.accessToken, groupId);
    const [num, mcq, essay] = await seedQuestions(app, a.accessToken, [numericSpec({ acceptedAnswers: ['1/2'] }), mcqSpec(), essaySpec()]);
    const examId = await seedExam(app, a.accessToken, { groupId, questions: [num, mcq, essay], status: 'ready' });
    const [qn, qm, qe] = [num, mcq, essay].map((b) => examQuestionId(examId, b));
    await one(a.accessToken, 'exam_result.submit', submit(examId, sid, [{ questionId: qn, numericAnswer: '0.25' }, { questionId: qm, selectedOption: 1 }]));
    expect(await row(a.accessToken, 'exam_results', examResultId(examId, sid))).toMatchObject({ autoScore: '1.00' });

    const r = (p: object) => one(a.accessToken, 'exam.regrade', { examId, ...p });
    expect(await r({ questionId: qn, action: 'set_key', correctOptions: [0] })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await r({ questionId: qn, action: 'set_key', acceptedAnswers: ['1e3'] })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await r({ questionId: qm, action: 'set_key', acceptedAnswers: ['1'] })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await r({ questionId: qe, action: 'set_key', acceptedAnswers: ['1'] })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await r({ questionId: qe, action: 'set_key', correctOptions: [0] })).toMatchObject({ status: 'rejected', code: 'validation_failed' });

    expect(await r({ questionId: qn, action: 'set_key', acceptedAnswers: ['1/4', '0.5'] })).toMatchObject({ status: 'applied' });
    expect(await row(a.accessToken, 'exam_results', examResultId(examId, sid))).toMatchObject({ autoScore: '2.00' });
    const f = await file(a.accessToken, examId, 'questions');
    expect(f.json.questions.find((x: { id: string }) => x.id === qn)).toMatchObject({ acceptedAnswers: ['1/4', '0.5'] });
  });

  describe('approved mixed results', () => {
    /** One 1-mark MCQ (answered wrong) and a 4-mark essay. */
    async function mixed() {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const sid = await student(a.accessToken, groupId);
      const [mcq, essay] = await seedQuestions(app, a.accessToken, [mcqSpec(), essaySpec({ defaultMarks: '4.00' })]);
      const examId = await seedExam(app, a.accessToken, { groupId, questions: [mcq, essay], status: 'finished' });
      const [qm, qe] = [mcq, essay].map((b) => examQuestionId(examId, b));
      await one(a.accessToken, 'exam_result.submit', submit(examId, sid, [{ questionId: qm, selectedOption: 0 }, { questionId: qe, textAnswer: 'essay' }]));
      return { a, sid, examId, qm, qe, id: examResultId(examId, sid) };
    }

    it('cancelling the MCQ keeps the result approved and visible and audits grade_changed', async () => {
      const { a, sid, examId, qm, qe, id } = await mixed();
      await one(a.accessToken, 'essay.grade', { examId, studentId: sid, questionId: qe, marks: '3.00' });
      expect(await one(a.accessToken, 'exam_result.approve', { examId, studentIds: [sid] })).toMatchObject({ data: { approved: [sid] } });
      expect(await row(a.accessToken, 'exam_results', id)).toMatchObject({ essayState: 'approved', familyVisible: true, score: '3.00', percentage: '60.00' });

      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: qm, action: 'cancel' })).toMatchObject({ status: 'applied' });
      expect(await row(a.accessToken, 'exam_results', id)).toMatchObject({ essayState: 'approved', familyVisible: true, score: '4.00', percentage: '80.00', rank: 1 });
      const changed = await tdb.owner.query("select data from audit_log where action = 'exam_result.grade_changed' and entity_id = $1", [id]);
      expect(changed.rows).toHaveLength(1);
      expect(changed.rows[0].data).toMatchObject({ reason: 'exam.regrade', before: { score: '3.00', essayState: 'approved' }, after: { score: '4.00', essayState: 'approved' }, familyVisible: true });
      expect(await count("audit_log where action = 'exam.regraded'")).toBe(1);
      expect(await family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, sid))).toEqual([id]);
    });

    it('T7-m2: restoring an essay after approval drops the result to pending (hidden) until it is graded', async () => {
      const { a, sid, examId, qe, id } = await mixed();
      // Cancel the essay before approval: nothing to grade, so approval goes through.
      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: qe, action: 'cancel' })).toMatchObject({ status: 'applied' });
      expect(await row(a.accessToken, 'exam_results', id)).toMatchObject({ essaysTotal: 0, essayState: 'none', familyVisible: true });
      expect(await one(a.accessToken, 'exam_result.approve', { examId, studentIds: [sid] })).toMatchObject({ data: { approved: [sid] } });
      expect(await row(a.accessToken, 'exam_results', id)).toMatchObject({ essayState: 'none', score: '4.00' });

      // Restore: the essay is ungraded (0 marks); the family must not see the result as approved.
      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: qe, action: 'restore' })).toMatchObject({ status: 'applied' });
      expect(await row(a.accessToken, 'exam_results', id)).toMatchObject({ essaysTotal: 1, essaysGraded: 0, essayState: 'pending', familyVisible: false, score: '0.00', rank: null });
      expect(await family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, sid))).toEqual([]);

      // Once graded, the existing approval of this submission applies again.
      expect(await one(a.accessToken, 'essay.grade', { examId, studentId: sid, questionId: qe, marks: '2.00' })).toMatchObject({ status: 'applied', data: { essayState: 'approved', familyVisible: true } });
      expect(await family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, sid))).toEqual([id]);
    });

    it('T5-m3: after a regrade both file routes return 200 with the feed hashes', async () => {
      const { a, examId, qm, qe } = await mixed();
      for (const p of [{ questionId: qe, action: 'cancel' }, { questionId: qm, action: 'set_key', correctOptions: [0, 1] }]) {
        expect(await one(a.accessToken, 'exam.regrade', { examId, ...p })).toMatchObject({ status: 'applied' });
        const exam = (await row(a.accessToken, 'exams', examId))!;
        expect((await file(a.accessToken, examId, 'questions')).hash).toBe(exam.questionsHash);
        const essays = await file(a.accessToken, examId, 'essays');
        expect(essays.hash).toBe(exam.essaysHash);
        expect(essays.json.questions).toEqual([expect.objectContaining({ id: qe, cancelled: true })]);
      }
      // R8: marksPool still counts the cancelled essay (it awards full marks), matching the result totalMarks.
      expect(await row(a.accessToken, 'exams', examId)).toMatchObject({ marksPool: '5.00', questionCount: 2, essayCount: 1 });
    });

    it('a stale stored hash is a 500 with a stable code', async () => {
      const { a, examId } = await mixed();
      await tdb.owner.query("update exams set questions_hash = repeat('0', 64) where id = $1", [examId]);
      const r = await request(app.getHttpServer()).get(`/exams/${examId}/questions-url`).set({ Authorization: `Bearer ${a.accessToken}` });
      expect(r.status).toBe(500);
      expect(r.body).toEqual({ error: { code: 'exam_file_out_of_date', message: expect.any(String) } });
      expect(r.body.error.message).not.toContain(examId);
    });
  });
});
