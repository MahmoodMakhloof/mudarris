import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { loadEnv } from '../../src/config/env';
import { examQuestionId, examResultId } from '../../src/exams/exam-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, feedAll, mcqSpec, numericSpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const CARD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD_ALPHABET[Math.floor(Math.random() * CARD_ALPHABET.length)]).join('');

/** exam_result.record_paper: teacher-entered paper sheets (Badawy PaperSheetOverOnlineResultException). */
describe('exam_result.record_paper', () => {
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
  const lastSeq = async (tenantId: string) => Number((await tdb.owner.query('select last_seq from tenant_sync_state where tenant_id = $1', [tenantId])).rows[0]?.last_seq ?? 0);
  const count = async (q: string, args: unknown[] = []) => (await tdb.owner.query(`select count(*)::int as n from ${q}`, args)).rows[0].n as number;
  const student = async (token: string, groupId?: string) => {
    const id = randomUUID();
    const r = await one(token, 'student.create', { id, cardCode: cardCode(), name: 'S', ...(groupId ? { groupId } : {}) });
    if (r.status !== 'applied') throw new Error(JSON.stringify(r));
    return id;
  };
  const resultRow = async (token: string, id: string) => (await feedAll(app, token)).changes.filter((c) => c.entity === 'exam_results' && c.id === id).at(-1);

  /** 5 one-mark MCQs (key 1) and 1 one-mark numeric; `kind` paper unless given; status finished (R11: family-visible). */
  async function setup(kind: 'paper' | 'online' = 'paper') {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const sid = await student(a.accessToken, groupId);
    const bank = await seedQuestions(app, a.accessToken, [mcqSpec(), mcqSpec(), mcqSpec(), mcqSpec(), mcqSpec(), numericSpec()]);
    const examId = await seedExam(app, a.accessToken, { groupId, kind, questions: bank, status: 'finished' });
    const qids = bank.map((b) => examQuestionId(examId, b));
    return { a, groupId, sid, examId, mcqs: qids.slice(0, 5), numeric: qids[5] };
  }

  /** The first `correct` MCQs get the key (1), the rest option 0; the numeric marked as given. */
  const sheet = (mcqs: string[], numeric: string, correct: number, numericOk: boolean) => [
    ...mcqs.map((questionId, i) => ({ questionId, selectedOption: i < correct ? 1 : 0 })),
    { questionId: numeric, numericMarkedCorrect: numericOk },
  ];

  it('scores a paper sheet: 4 MCQs + marked numeric → 5.00 of 6.00, 83.33%, family-visible; audited', async () => {
    const { a, sid, examId, mcqs, numeric } = await setup();
    const r = await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 4, true) });
    const id = examResultId(examId, sid);
    expect(r).toMatchObject({ status: 'applied', entityId: id, data: { revision: 1, status: 'submitted', score: '5.00', totalMarks: '6.00', percentage: '83.33', essayState: 'none' } });
    const row = (await resultRow(a.accessToken, id))!.data!;
    expect(row).toMatchObject({ source: 'paper', attempt: 0, revision: 1, status: 'submitted', score: '5.00', totalMarks: '6.00', percentage: '83.33', rank: 1, essayState: 'none', familyVisible: true });
    const numericAnswer = (row.answers as { questionId: string; numericMarkedCorrect: boolean | null; isCorrect: boolean }[]).find((x) => x.questionId === numeric);
    expect(numericAnswer).toMatchObject({ numericMarkedCorrect: true, isCorrect: true, awardedMarks: '1.00' });
    const sub = (await tdb.owner.query('select source, attempt, revision, status from exam_result_submissions where result_id = $1', [id])).rows;
    expect(sub).toEqual([{ source: 'paper', attempt: 0, revision: 1, status: 'submitted' }]);
    const audit = (await tdb.owner.query(`select actor_id, data from audit_log where action = 'exam_result.paper_recorded'`)).rows;
    expect(audit).toHaveLength(1);
    expect(audit[0].data).toMatchObject({ examId, studentId: sid, revision: 1, overrideScore: null, after: { score: '5.00', percentage: '83.33' } });
  });

  it('re-recording: the last arrival wins among paper entries; both submissions stored', async () => {
    const { a, sid, examId, mcqs, numeric } = await setup();
    await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 4, true) });
    const r = await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 3, true) });
    expect(r).toMatchObject({ status: 'applied', data: { revision: 2, score: '4.00', percentage: '66.67' } });
    expect(await count('exam_result_submissions where result_id = $1', [examResultId(examId, sid)])).toBe(2);
    // The identical first sheet again is a new arrival (revision 3) and wins back.
    const again = await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 4, true) });
    expect(again).toMatchObject({ status: 'applied', data: { revision: 3, score: '5.00' } });
    expect(await count('exam_result_submissions where result_id = $1', [examResultId(examId, sid)])).toBe(3);
  });

  it('overrideScore replaces the computed score; with an essay in the set → typed_score_with_essays', async () => {
    const { a, groupId, sid, examId, mcqs, numeric } = await setup();
    const r = await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 1, false), overrideScore: '5.50' });
    expect(r).toMatchObject({ status: 'applied', data: { score: '5.50', totalMarks: '6.00', percentage: '91.67' } });

    const [mcq, essay] = await seedQuestions(app, a.accessToken, [mcqSpec(), essaySpec({ defaultMarks: '4.00' })]);
    const essayExam = await seedExam(app, a.accessToken, { groupId, kind: 'paper', questions: [mcq, essay], status: 'finished' });
    const answers = [{ questionId: examQuestionId(essayExam, mcq), selectedOption: 1 }];
    expect(await one(a.accessToken, 'exam_result.record_paper', { examId: essayExam, studentId: sid, answers, overrideScore: '3.00' })).toMatchObject({
      status: 'rejected',
      code: 'typed_score_with_essays',
    });
    // A rejection rolls back the result row it would have created.
    expect(await count('exam_results where exam_id = $1', [essayExam])).toBe(0);
    // Without an override, the essay is graded through essay.grade and the result waits for approval.
    expect(await one(a.accessToken, 'exam_result.record_paper', { examId: essayExam, studentId: sid, answers })).toMatchObject({
      status: 'applied',
      data: { score: '1.00', totalMarks: '5.00', essayState: 'pending' },
    });
    const g = await one(a.accessToken, 'essay.grade', { examId: essayExam, studentId: sid, questionId: examQuestionId(essayExam, essay), marks: '3.50' });
    expect(g).toMatchObject({ status: 'applied', data: { score: '4.50', essaysGraded: 1, familyVisible: false } });
  });

  it('R7: an overrideScore above the student total → marks_exceed_exam; equal to the total is accepted', async () => {
    const { a, sid, examId, mcqs, numeric } = await setup();
    expect(await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 1, false), overrideScore: '6.01' })).toMatchObject({
      status: 'rejected',
      code: 'marks_exceed_exam',
    });
    expect(await count('exam_results where exam_id = $1', [examId])).toBe(0);
    expect(await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: [], overrideScore: '6.00' })).toMatchObject({
      status: 'applied',
      data: { score: '6.00', totalMarks: '6.00', percentage: '100.00' },
    });
  });

  it('T8-m3 (R4): a cancelled essay never blocks a typed score', async () => {
    const { a, groupId, sid } = await setup();
    const [mcq, essay] = await seedQuestions(app, a.accessToken, [mcqSpec(), essaySpec({ defaultMarks: '4.00' })]);
    const examId = await seedExam(app, a.accessToken, { groupId, kind: 'paper', questions: [mcq, essay], status: 'finished' });
    expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: examQuestionId(examId, essay), action: 'cancel' })).toMatchObject({ status: 'applied' });
    const r = await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: [], overrideScore: '4.50' });
    expect(r).toMatchObject({ status: 'applied', data: { score: '4.50', totalMarks: '5.00', essayState: 'none' } });
    expect((await resultRow(a.accessToken, examResultId(examId, sid)))!.data).toMatchObject({ familyVisible: true, essaysTotal: 0 });
  });

  it('R12: a paper entry stores the exam status at receipt', async () => {
    const { a, sid, examId, mcqs, numeric } = await setup();
    await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 1, false) });
    expect((await tdb.owner.query('select exam_status_at_receipt from exam_result_submissions')).rows).toEqual([{ exam_status_at_receipt: 'finished' }]);
  });

  it('a result whose winner is online → result_is_online; the online result is unchanged', async () => {
    const { a, sid, examId, mcqs, numeric } = await setup('online');
    const online = { examId, studentId: sid, attempt: 0, revision: 1, status: 'submitted', answers: mcqs.map((questionId) => ({ questionId, selectedOption: 1 })), startedAt: '2026-12-10T09:00:00.000Z' };
    expect((await one(a.accessToken, 'exam_result.submit', online)).status).toBe('applied');
    const before = await resultRow(a.accessToken, examResultId(examId, sid));
    const seq = await lastSeq(a.tenantId);
    expect(await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 1, false) })).toMatchObject({
      status: 'rejected',
      code: 'result_is_online',
    });
    expect(await lastSeq(a.tenantId)).toBe(seq);
    expect(await resultRow(a.accessToken, examResultId(examId, sid))).toEqual(before);
    expect(await count(`exam_result_submissions where source = 'paper'`)).toBe(0);
  });

  it('an online submit arriving after a paper entry is applied and wins', async () => {
    const { a, sid, examId, mcqs, numeric } = await setup('online');
    await one(a.accessToken, 'exam_result.record_paper', { examId, studentId: sid, answers: sheet(mcqs, numeric, 5, true) });
    const online = { examId, studentId: sid, attempt: 0, revision: 1, status: 'submitted', answers: mcqs.map((questionId, i) => ({ questionId, selectedOption: i < 2 ? 1 : 0 })), startedAt: '2026-12-10T09:00:00.000Z' };
    expect(await one(a.accessToken, 'exam_result.submit', online)).toMatchObject({ status: 'applied', data: { score: '2.00' } });
    expect((await resultRow(a.accessToken, examResultId(examId, sid)))!.data).toMatchObject({ source: 'online', score: '2.00', percentage: '33.33' });
    expect(await count('exam_result_submissions where result_id = $1', [examResultId(examId, sid)])).toBe(2);
  });

  it('validation, not_found and permission', async () => {
    const { a, sid, examId, mcqs, numeric } = await setup();
    const base = { examId, studentId: sid, answers: sheet(mcqs, numeric, 1, false) };
    // Online-only answer fields, an out-of-range option, duplicate questions and a bad marks string.
    for (const bad of [
      { ...base, answers: [{ questionId: numeric, numericAnswer: '1/2' }] },
      { ...base, answers: [{ questionId: mcqs[0], selectedOption: 6 }] },
      { ...base, answers: [{ questionId: mcqs[0], selectedOption: 1 }, { questionId: mcqs[0], selectedOption: 0 }] },
      { ...base, answers: Array.from({ length: 301 }, () => ({ questionId: randomUUID() })) },
      { ...base, overrideScore: '5.5.0' },
      { ...base, attempt: 0 },
    ]) {
      expect(await one(a.accessToken, 'exam_result.record_paper', bad)).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    }
    expect(await one(a.accessToken, 'exam_result.record_paper', { ...base, examId: randomUUID() })).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect(await one(a.accessToken, 'exam_result.record_paper', { ...base, studentId: randomUUID() })).toMatchObject({ status: 'rejected', code: 'not_found' });

    const runner = await staffSession(app, a.accessToken, { email: 'r@mail.com', role: 'assistant', permissions: ['run_exams'] });
    expect(await one(runner, 'exam_result.record_paper', base)).toMatchObject({ status: 'rejected', code: 'forbidden' });
    const grader = await staffSession(app, a.accessToken, { email: 'g@mail.com', role: 'assistant', permissions: ['grade_exams'] });
    expect(await one(grader, 'exam_result.record_paper', base)).toMatchObject({ status: 'applied', data: { score: '1.00' } });
  });

  describe('a paper exam without questions: marks only', () => {
    const base = (groupId: string) => ({ id: randomUUID(), kind: 'paper', groupId, title: 'امتحان الشهر', subject: 'رياضيات', examDate: '2026-12-10', durationMinutes: 60 });
    const examRow = async (token: string, id: string) => (await feedAll(app, token)).changes.filter((c) => c.entity === 'exams' && c.id === id).at(-1)!.data!;

    it('every mark is out of the typed total; ranked, and shown to the family when it finishes', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const [s1, s2] = [await student(a.accessToken, groupId), await student(a.accessToken, groupId)];
      const exam = { ...base(groupId), paperTotal: '20' };
      expect(await one(a.accessToken, 'exam.create', exam)).toMatchObject({ status: 'applied' });
      expect(await examRow(a.accessToken, exam.id)).toMatchObject({ kind: 'paper', paperTotal: '20.00', questionCount: 0, marksPool: '0.00' });
      const mark = (studentId: string, overrideScore: string) => one(a.accessToken, 'exam_result.record_paper', { examId: exam.id, studentId, answers: [], overrideScore });
      expect(await mark(s1, '17.5')).toMatchObject({ status: 'applied', data: { score: '17.50', totalMarks: '20.00', percentage: '87.50', essayState: 'none' } });
      expect(await mark(s2, '19')).toMatchObject({ status: 'applied', data: { percentage: '95.00' } });
      expect(await mark(s2, '20.5')).toMatchObject({ status: 'rejected', code: 'marks_exceed_exam' });
      // Nothing to prepare or run: marks typed while it is a draft count, and it finishes from there.
      expect(await one(a.accessToken, 'exam.set_status', { examId: exam.id, status: 'finished' })).toMatchObject({ status: 'applied' });
      expect((await resultRow(a.accessToken, examResultId(exam.id, s1)))!.data).toMatchObject({ rank: 2, familyVisible: true, totalMarks: '20.00' });
      expect((await resultRow(a.accessToken, examResultId(exam.id, s2)))!.data).toMatchObject({ rank: 1, familyVisible: true });
      // A total typed wrong is corrected later: every result follows it.
      expect(await one(a.accessToken, 'exam.patch', { id: exam.id, fields: { paperTotal: '25.00' } })).toMatchObject({ status: 'applied' });
      expect((await resultRow(a.accessToken, examResultId(exam.id, s1)))!.data).toMatchObject({ totalMarks: '25.00', percentage: '70.00' });
    });

    it('a paper exam with questions still finishes only once it is ready', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const [q] = await seedQuestions(app, a.accessToken, [mcqSpec()]);
      const exam = { ...base(groupId), paperTotal: '20.00' };
      await one(a.accessToken, 'exam.create', exam);
      await one(a.accessToken, 'exam.set_questions', { examId: exam.id, questions: [{ bankQuestionId: q }] });
      expect(await one(a.accessToken, 'exam.set_status', { examId: exam.id, status: 'finished' })).toMatchObject({ status: 'rejected', code: 'invalid_transition' });
    });

    it('an online exam has no typed total, and turning a paper exam online drops it', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      expect(await one(a.accessToken, 'exam.create', { ...base(groupId), kind: 'online', paperTotal: '20.00' })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      const exam = { ...base(groupId), paperTotal: '20.00' };
      await one(a.accessToken, 'exam.create', exam);
      expect(await one(a.accessToken, 'exam.patch', { id: exam.id, fields: { kind: 'online', paperTotal: '10.00' } })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      expect(await one(a.accessToken, 'exam.patch', { id: exam.id, fields: { kind: 'online' } })).toMatchObject({ status: 'applied' });
      expect(await examRow(a.accessToken, exam.id)).toMatchObject({ kind: 'online', paperTotal: null });
      for (const paperTotal of ['0.00', '-5', 'x']) {
        expect(await one(a.accessToken, 'exam.create', { ...base(groupId), paperTotal })).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      }
    });
  });
});
