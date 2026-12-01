import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import type { Kysely } from 'kysely';
import { loadEnv } from '../../src/config/env';
import { KYSELY } from '../../src/db/kysely';
import type { DB } from '../../src/db/schema';
import { ExamFamilyReads } from '../../src/exams/exam-family-reads.service';
import { examQuestionId, examResultId } from '../../src/exams/exam-ids';
import { withTenant } from '../../src/tenancy/with-tenant';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, familyResultIds, feedAll, mcqSpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const CARD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD_ALPHABET[Math.floor(Math.random() * CARD_ALPHABET.length)]).join('');
const sub = (token: string): string => JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8')).sub;

/** essay.grade, exam_result.approve, exam_result.set_bonus and the family gate (Review Focus 1 and 5, R5, R11, R12). */
describe('essay grading, approval gating, bonus', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let db: Kysely<DB>;
  let reads: ExamFamilyReads;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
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

  const one = async (token: string, type: string, payload: object, opts: { clientTs?: string; commandId?: string } = {}) =>
    (await postCommands(app, token, [cmd(type, payload, opts)])).body.results[0];
  const lastSeq = async (tenantId: string) => Number((await tdb.owner.query('select last_seq from tenant_sync_state where tenant_id = $1', [tenantId])).rows[0]?.last_seq ?? 0);
  const count = async (q: string, args: unknown[] = []) => (await tdb.owner.query(`select count(*)::int as n from ${q}`, args)).rows[0].n as number;
  const student = async (token: string, groupId?: string) => {
    const id = randomUUID();
    const r = await one(token, 'student.create', { id, cardCode: cardCode(), name: 'S', ...(groupId ? { groupId } : {}) });
    if (r.status !== 'applied') throw new Error(JSON.stringify(r));
    return id;
  };
  const resultRow = async (token: string, id: string) => (await feedAll(app, token)).changes.find((c) => c.entity === 'exam_results' && c.id === id)?.data;
  const submit = (examId: string, studentId: string, answers: object[], over: Record<string, unknown> = {}) => ({
    examId, studentId, attempt: 0, revision: 1, status: 'submitted', answers, startedAt: '2026-12-10T09:00:00.000Z', submittedAt: '2026-12-10T09:30:00.000Z', ...over,
  });
  const family = <T>(tenantId: string, fn: (trx: Parameters<Parameters<typeof withTenant>[2]>[0]) => Promise<T>) => withTenant(db, tenantId, fn);

  describe('Review Focus 1: two devices grade the same essay offline', () => {
    /** MCQ, a 10-mark essay (Q7) and a 6-mark essay; one submitted student. */
    async function exam(token: string, groupId: string, sid: string) {
      const [mcq, q7, six] = await seedQuestions(app, token, [mcqSpec(), essaySpec({ defaultMarks: '10.00' }), essaySpec({ defaultMarks: '6.00' })]);
      const examId = await seedExam(app, token, { groupId, questions: [mcq, q7, six], status: 'finished' });
      const ids = [mcq, q7, six].map((b) => examQuestionId(examId, b));
      const answers = [{ questionId: ids[0], selectedOption: 1 }, { questionId: ids[1], textAnswer: 'Q7 answer' }, { questionId: ids[2], textAnswer: 'six' }];
      expect((await one(token, 'exam_result.submit', submit(examId, sid, answers))).status).toBe('applied');
      return { examId, mcq: ids[0], q7: ids[1], six: ids[2] };
    }

    it('B (10:05) beats A (10:00) in both arrival orders; identical answers; replay adds nothing', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const b = await staffSession(app, a.accessToken, { email: 'b@mail.com', role: 'assistant', permissions: ['grade_exams', 'view_results'] });
      const bId = sub(b);
      const groupId = await seedGroup(app, a.accessToken);
      const sid = await student(a.accessToken, groupId);

      const runs: { examId: string; q7: string; answers: Record<string, unknown>[]; batches: ReturnType<typeof cmd>[] }[] = [];
      for (const bFirst of [true, false]) {
        const e = await exam(a.accessToken, groupId, sid);
        const gA = cmd('essay.grade', { examId: e.examId, studentId: sid, questionId: e.q7, marks: '5.00' }, { clientTs: '2026-11-30T10:00:00.000Z' });
        const gB = cmd('essay.grade', { examId: e.examId, studentId: sid, questionId: e.q7, marks: '7.00', feedback: 'good' }, { clientTs: '2026-11-30T10:05:00.000Z' });
        const order: [string, ReturnType<typeof cmd>][] = bFirst ? [[b, gB], [a.accessToken, gA]] : [[a.accessToken, gA], [b, gB]];
        for (const [token, c] of order) expect((await postCommands(app, token, [c])).body.results[0]).toMatchObject({ status: 'applied', entityId: examResultId(e.examId, sid) });
        const row = (await tdb.owner.query('select answers, essay_score, score from exam_results where id = $1', [examResultId(e.examId, sid)])).rows[0];
        expect(row).toMatchObject({ essay_score: '7.00', score: '8.00' });
        const q7 = row.answers.find((x: { questionId: string }) => x.questionId === e.q7);
        expect(q7).toMatchObject({ awardedMarks: '7.00', gradedBy: bId, feedback: 'good', gradedAt: '2026-11-30T10:05:00.000Z' });
        expect(await count('essay_grade_events where result_id = $1', [examResultId(e.examId, sid)])).toBe(2);
        runs.push({ examId: e.examId, q7: e.q7, answers: row.answers, batches: [gA, gB] });

        // Over-marking and grading an MCQ are refused.
        expect(await one(a.accessToken, 'essay.grade', { examId: e.examId, studentId: sid, questionId: e.six, marks: '9.00' })).toMatchObject({ status: 'rejected', code: 'marks_exceed_question' });
        expect(await one(b, 'essay.grade', { examId: e.examId, studentId: sid, questionId: e.mcq, marks: '1.00' })).toMatchObject({ status: 'rejected', code: 'not_an_essay' });
      }
      // The answers jsonb is identical (question ids differ per exam, and answers are stored in questionId
      // order (T6-m1): compare as a set without the ids).
      const byPosition = (r: (typeof runs)[number]) =>
        r.answers.map(({ questionId, ...rest }) => JSON.stringify({ ...rest, q7: questionId === r.q7 })).sort();
      expect(byPosition(runs[1])).toEqual(byPosition(runs[0]));

      // Replaying both batches: replayed, no event, no seq, no audit.
      const seq = await lastSeq(a.tenantId);
      const events = await count('essay_grade_events');
      const audits = await count('audit_log');
      for (const r of runs) {
        expect((await postCommands(app, a.accessToken, [r.batches[0]])).body.results[0]).toMatchObject({ replayed: true });
        expect((await postCommands(app, b, [r.batches[1]])).body.results[0]).toMatchObject({ replayed: true });
      }
      expect(await lastSeq(a.tenantId)).toBe(seq);
      expect(await count('essay_grade_events')).toBe(events);
      expect(await count('audit_log')).toBe(audits);
    });

    it('an equal clientTs is broken by the larger event id; essay.graded is audited', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const sid = await student(a.accessToken, groupId);
      const e = await exam(a.accessToken, groupId, sid);
      const ts = '2026-11-30T10:00:00.000Z';
      const big = 'ffffffff-ffff-4fff-bfff-ffffffffffff';
      const small = '00000000-0000-4000-8000-000000000001';
      await one(a.accessToken, 'essay.grade', { examId: e.examId, studentId: sid, questionId: e.q7, marks: '3.00' }, { clientTs: ts, commandId: big });
      await one(a.accessToken, 'essay.grade', { examId: e.examId, studentId: sid, questionId: e.q7, marks: '9.00' }, { clientTs: ts, commandId: small });
      const row = await resultRow(a.accessToken, examResultId(e.examId, sid));
      expect((row?.answers as { questionId: string; awardedMarks: string }[]).find((x) => x.questionId === e.q7)?.awardedMarks).toBe('3.00');
      const audit = await tdb.owner.query("select data from audit_log where action = 'essay.graded' order by at");
      expect(audit.rows).toHaveLength(2);
      expect(audit.rows[0].data).toMatchObject({ examId: e.examId, studentId: sid, questionId: e.q7, marks: '3.00', eventId: big, effectiveTs: ts, after: { essayState: 'pending' } });
    });

    it('an unknown exam, student or result; a question of another exam; schema; permission', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const sid = await student(a.accessToken, groupId);
      const other = await student(a.accessToken, groupId);
      const e = await exam(a.accessToken, groupId, sid);
      const e2 = await exam(a.accessToken, groupId, sid);
      const g = (over: object) => ({ examId: e.examId, studentId: sid, questionId: e.q7, marks: '1.00', ...over });
      expect(await one(a.accessToken, 'essay.grade', g({ examId: randomUUID() }))).toMatchObject({ status: 'rejected', code: 'not_found' });
      expect(await one(a.accessToken, 'essay.grade', g({ studentId: randomUUID() }))).toMatchObject({ status: 'rejected', code: 'not_found' });
      expect(await one(a.accessToken, 'essay.grade', g({ studentId: other }))).toMatchObject({ status: 'rejected', code: 'result_not_found' });
      // T5-m2: the question must be an essay of THIS exam's frozen snapshot.
      expect(await one(a.accessToken, 'essay.grade', g({ questionId: e2.q7 }))).toMatchObject({ status: 'rejected', code: 'not_an_essay' });
      expect(await one(a.accessToken, 'essay.grade', g({ questionId: randomUUID() }))).toMatchObject({ status: 'rejected', code: 'not_an_essay' });
      for (const bad of [{ marks: '1.005' }, { marks: 5 }, { feedback: 'x'.repeat(1001) }, { extra: 1 }, { questionId: 'nope' }]) {
        expect(await one(a.accessToken, 'essay.grade', g(bad))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      }
      const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier' });
      expect(await one(cashier, 'essay.grade', g({}))).toMatchObject({ status: 'rejected', code: 'forbidden' });
      // essayGraders is a work list, not a lock: an unlisted grade_exams holder may grade.
      expect(await one(a.accessToken, 'exam.patch', { id: e.examId, fields: { essayGraders: [{ staffId: a.userId, questionIds: [e.six] }] } })).toMatchObject({ status: 'applied' });
      const grader = await staffSession(app, a.accessToken, { email: 'g@mail.com', role: 'assistant', permissions: ['grade_exams'] });
      expect(await one(grader, 'essay.grade', g({ marks: '10.00' }))).toMatchObject({ status: 'applied' });
    });
  });

  describe('Review Focus 5: approval gating', () => {
    /** 8 one-mark MCQs (all answered correctly) and 2 six-mark essays (with answer photos). */
    async function scenario() {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const s1 = await student(a.accessToken, groupId);
      const s2 = await student(a.accessToken, groupId);
      const bank = await seedQuestions(app, a.accessToken, [...Array.from({ length: 8 }, () => mcqSpec()), essaySpec({ defaultMarks: '6.00' }), essaySpec({ defaultMarks: '6.00' })]);
      const examId = await seedExam(app, a.accessToken, { groupId, questions: bank, status: 'finished' });
      const ids = bank.map((b) => examQuestionId(examId, b));
      const photo = randomUUID();
      const answers = [...ids.slice(0, 8).map((questionId) => ({ questionId, selectedOption: 1 })), { questionId: ids[8], textAnswer: 'e1', photoIds: [photo] }, { questionId: ids[9], textAnswer: 'e2' }];
      return { a, s1, s2, examId, e1: ids[8], e2: ids[9], answers, photo };
    }

    it('pending and hidden until approved; a later grade audits grade_changed; a new attempt hides again', async () => {
      const { a, s1, examId, e1, e2, answers, photo } = await scenario();
      const id = examResultId(examId, s1);
      await one(a.accessToken, 'exam_result.submit', submit(examId, s1, answers));
      expect(await resultRow(a.accessToken, id)).toMatchObject({ essayState: 'pending', familyVisible: false, familyVisibleAt: null, essaysTotal: 2, essaysGraded: 0 });
      expect(await family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, s1))).toEqual([]);
      expect(await family(a.tenantId, (trx) => reads.detail(trx, a.tenantId, s1, examId))).toBeNull();

      expect(await one(a.accessToken, 'essay.grade', { examId, studentId: s1, questionId: e1, marks: '4.00' })).toMatchObject({ status: 'applied', data: { essayState: 'pending' } });
      expect(await one(a.accessToken, 'essay.grade', { examId, studentId: s1, questionId: e2, marks: '5.00' })).toMatchObject({ status: 'applied', data: { essaysGraded: 2 } });
      expect(await resultRow(a.accessToken, id)).toMatchObject({ essayState: 'pending', familyVisible: false, score: '17.00', rank: null });
      expect(await family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, s1))).toEqual([]);

      expect(await one(a.accessToken, 'exam_result.approve', { examId, studentIds: [s1] })).toMatchObject({ status: 'applied', data: { approved: [s1], skipped: [] } });
      const approved = await resultRow(a.accessToken, id);
      expect(approved).toMatchObject({ essayState: 'approved', score: '17.00', percentage: '85.00', familyVisible: true, familyVisibleAt: expect.any(String), rank: 1, approvedBy: a.userId, approvedAt: expect.any(String) });
      expect(await family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, s1))).toEqual([id]);
      const detail = await family(a.tenantId, (trx) => reads.detail(trx, a.tenantId, s1, examId));
      expect(detail?.photoUrls).toEqual([expect.stringContaining(photo)]);
      const approvedAudit = await tdb.owner.query("select data from audit_log where action = 'exam_result.approved' and entity_id = $1", [id]);
      expect(approvedAudit.rows).toHaveLength(1);
      expect(approvedAudit.rows[0].data).toMatchObject({ examId, studentId: s1, before: { essayState: 'pending' }, after: { essayState: 'approved', rank: 1 } });
      // Approving again changes nothing.
      const seq = await lastSeq(a.tenantId);
      expect(await one(a.accessToken, 'exam_result.approve', { examId, studentIds: [s1] })).toMatchObject({ status: 'applied', data: { approved: [s1] } });
      expect(await lastSeq(a.tenantId)).toBe(seq);

      expect(await one(a.accessToken, 'essay.grade', { examId, studentId: s1, questionId: e2, marks: '6.00' })).toMatchObject({ status: 'applied' });
      expect(await resultRow(a.accessToken, id)).toMatchObject({ essayState: 'approved', score: '18.00', familyVisible: true, familyVisibleAt: approved?.familyVisibleAt });
      const changed = await tdb.owner.query("select data from audit_log where action = 'exam_result.grade_changed' and entity_id = $1", [id]);
      expect(changed.rows).toHaveLength(1);
      expect(changed.rows[0].data).toMatchObject({ reason: 'essay.grade', before: { score: '17.00' }, after: { score: '18.00' } });

      // A new winning submission (attempt 1) needs approval again; familyVisibleAt is kept.
      expect(await one(a.accessToken, 'exam_result.submit', submit(examId, s1, answers, { attempt: 1 }))).toMatchObject({ status: 'applied', data: { essayState: 'pending' } });
      expect(await resultRow(a.accessToken, id)).toMatchObject({ essayState: 'pending', familyVisible: false, familyVisibleAt: approved?.familyVisibleAt, rank: null });
      expect(await family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, s1))).toEqual([]);
    });

    it('an ungraded essay or a missing / other-tenant result is skipped and stays hidden', async () => {
      const { a, s1, s2, examId, e1, answers } = await scenario();
      await one(a.accessToken, 'exam_result.submit', submit(examId, s1, answers));
      await one(a.accessToken, 'essay.grade', { examId, studentId: s1, questionId: e1, marks: '4.00' });
      const b = await signupTeacher(app, 'b@mail.com');
      const sb = await student(b.accessToken);
      const r = await one(a.accessToken, 'exam_result.approve', { examId, studentIds: [s1, s2, sb] });
      expect(r).toMatchObject({
        status: 'applied',
        data: { approved: [], skipped: [{ studentId: s1, code: 'essays_ungraded' }, { studentId: s2, code: 'result_not_found' }, { studentId: sb, code: 'result_not_found' }] },
      });
      expect(await resultRow(a.accessToken, examResultId(examId, s1))).toMatchObject({ essayState: 'pending', familyVisible: false, approvedBy: null });
      expect(await count("audit_log where action = 'exam_result.approved'")).toBe(0);
      expect(await one(a.accessToken, 'exam_result.approve', { examId: randomUUID(), studentIds: [s1] })).toMatchObject({ status: 'rejected', code: 'not_found' });
      for (const bad of [{ studentIds: [] }, { studentIds: [s1, s1] }, { studentIds: Array.from({ length: 201 }, () => randomUUID()) }]) {
        expect(await one(a.accessToken, 'exam_result.approve', { examId, ...bad })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      }
      const grader = await staffSession(app, a.accessToken, { email: 'g@mail.com', role: 'assistant', permissions: ['grade_exams'] });
      expect(await one(grader, 'exam_result.approve', { examId, studentIds: [s1] })).toMatchObject({ status: 'rejected', code: 'forbidden' });
    });
  });

  describe('exam_result.set_bonus', () => {
    it('"3.00" caps the effective score at the total; audited; forbidden without grade_exams', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const sid = await student(a.accessToken, groupId);
      const bank = await seedQuestions(app, a.accessToken, Array.from({ length: 10 }, () => mcqSpec()));
      const examId = await seedExam(app, a.accessToken, { groupId, questions: bank, status: 'finished' });
      const answers = bank.map((b, i) => ({ questionId: examQuestionId(examId, b), selectedOption: i < 8 ? 1 : 0 }));
      await one(a.accessToken, 'exam_result.submit', submit(examId, sid, answers));
      const id = examResultId(examId, sid);

      const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier' });
      expect(await one(cashier, 'exam_result.set_bonus', { examId, studentId: sid, bonus: '3.00' })).toMatchObject({ status: 'rejected', code: 'forbidden' });

      expect(await one(a.accessToken, 'exam_result.set_bonus', { examId, studentId: sid, bonus: '3.00' })).toMatchObject({
        status: 'applied', entityId: id, data: { score: '8.00', bonus: '3.00', effectiveScore: '10.00', percentage: '100.00' },
      });
      expect(await resultRow(a.accessToken, id)).toMatchObject({ manualBonus: '3.00', bonus: '3.00', effectiveScore: '10.00', percentage: '100.00', rank: 1 });
      const audit = await tdb.owner.query("select data from audit_log where action = 'exam_result.bonus_set' and entity_id = $1", [id]);
      expect(audit.rows).toHaveLength(1);
      expect(audit.rows[0].data).toMatchObject({ manualBonusBefore: '0.00', manualBonusAfter: '3.00', before: { effectiveScore: '8.00', percentage: '80.00' }, after: { effectiveScore: '10.00', percentage: '100.00' } });

      // The same bonus again: no write.
      const seq = await lastSeq(a.tenantId);
      expect(await one(a.accessToken, 'exam_result.set_bonus', { examId, studentId: sid, bonus: '3.00' })).toMatchObject({ status: 'applied' });
      expect(await lastSeq(a.tenantId)).toBe(seq);
      expect(await one(a.accessToken, 'exam_result.set_bonus', { examId, studentId: randomUUID(), bonus: '1.00' })).toMatchObject({ status: 'rejected', code: 'result_not_found' });
      expect(await one(a.accessToken, 'exam_result.set_bonus', { examId, studentId: sid, bonus: '-1.00' })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    });
  });

  describe('R11/R12: only a finished exam publishes; zero-mark exams never do', () => {
    it('a draft result is hidden and dropped on leaving draft; running hides; finished shows; finished → running hides again', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const sid = await student(a.accessToken, groupId);
      const bank = await seedQuestions(app, a.accessToken, Array.from({ length: 4 }, () => mcqSpec()));
      const examId = await seedExam(app, a.accessToken, { groupId, questions: bank });
      const id = examResultId(examId, sid);
      const all = bank.map((b) => ({ questionId: examQuestionId(examId, b), selectedOption: 1 }));
      const status = (to: string) => one(a.accessToken, 'exam.set_status', { examId, status: to });
      const visibleIds = () => family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, sid));

      await one(a.accessToken, 'exam_result.submit', submit(examId, sid, all));
      expect(await resultRow(a.accessToken, id)).toMatchObject({ status: 'submitted', score: '4.00', familyVisible: false, familyVisibleAt: null });
      expect(await visibleIds()).toEqual([]);

      // R12: the draft-time try-out never counts once the exam leaves draft.
      expect(await status('ready')).toMatchObject({ status: 'applied' });
      expect(await resultRow(a.accessToken, id)).toMatchObject({ status: null, score: '0.00', familyVisible: false });
      expect(await status('running')).toMatchObject({ status: 'applied' });
      await one(a.accessToken, 'exam_result.submit', submit(examId, sid, all.slice(0, 3), { revision: 1 }));
      // R11: an early finisher stays hidden while the exam runs.
      expect(await resultRow(a.accessToken, id)).toMatchObject({ status: 'submitted', score: '3.00', familyVisible: false, familyVisibleAt: null });
      expect(await visibleIds()).toEqual([]);

      expect(await status('finished')).toMatchObject({ status: 'applied' });
      const shown = await resultRow(a.accessToken, id);
      expect(shown).toMatchObject({ familyVisible: true, familyVisibleAt: expect.any(String) });
      expect(await visibleIds()).toEqual([id]);

      expect(await status('running')).toMatchObject({ status: 'applied' });
      expect(await resultRow(a.accessToken, id)).toMatchObject({ familyVisible: false, familyVisibleAt: shown?.familyVisibleAt });
      expect(await visibleIds()).toEqual([]);
      expect(await status('finished')).toMatchObject({ status: 'applied' });
      expect(await resultRow(a.accessToken, id)).toMatchObject({ familyVisible: true, familyVisibleAt: shown?.familyVisibleAt });
    });

    it('a zero-mark exam (bonus questions only) is hidden', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const sid = await student(a.accessToken, groupId);
      const [q] = await seedQuestions(app, a.accessToken, [mcqSpec()]);
      const examId = await seedExam(app, a.accessToken, { groupId, questions: [{ bankQuestionId: q, bonus: true }], status: 'finished' });
      await one(a.accessToken, 'exam_result.submit', submit(examId, sid, [{ questionId: examQuestionId(examId, q), selectedOption: 1 }]));
      expect(await resultRow(a.accessToken, examResultId(examId, sid))).toMatchObject({ status: 'submitted', totalMarks: '0.00', familyVisible: false, familyVisibleAt: null });
      expect(await family(a.tenantId, (trx) => familyResultIds(reads, trx, a.tenantId, sid))).toEqual([]);
    });
  });
});
