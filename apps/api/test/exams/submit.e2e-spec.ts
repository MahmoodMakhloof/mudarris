import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { loadEnv } from '../../src/config/env';
import { examQuestionId, examResultId } from '../../src/exams/exam-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { feedAll, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const CARD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD_ALPHABET[Math.floor(Math.random() * CARD_ALPHABET.length)]).join('');

describe('exam_result.submit', () => {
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
  const student = async (token: string, groupId?: string) => {
    const id = randomUUID();
    const r = await one(token, 'student.create', { id, cardCode: cardCode(), name: 'S', ...(groupId ? { groupId } : {}) });
    if (r.status !== 'applied') throw new Error(JSON.stringify(r));
    return id;
  };
  const resultRow = async (token: string, id: string) => (await feedAll(app, token)).changes.find((c) => c.entity === 'exam_results' && c.id === id);

  /** A teacher, a group with two students and a 10-question one-mark MCQ exam (key: option 1), status `finished` unless given. */
  async function setup(settings?: Record<string, unknown>, status: 'draft' | 'ready' | 'running' | 'finished' = 'finished') {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const s1 = await student(a.accessToken, groupId);
    const s2 = await student(a.accessToken, groupId);
    const bank = await seedQuestions(app, a.accessToken, Array.from({ length: 10 }, () => ({})));
    // Finished by default: only a finished exam's results are family-visible (R11).
    const examId = await seedExam(app, a.accessToken, { groupId, questions: bank, ...(settings ? { settings } : {}), ...(status === 'draft' ? {} : { status }) });
    const qids = bank.map((b) => examQuestionId(examId, b));
    return { a, groupId, s1, s2, examId, qids };
  }

  /** Answers: the first `correct` questions get the key (1), the rest option 0. */
  const answers = (qids: string[], correct: number) => qids.map((questionId, i) => ({ questionId, selectedOption: i < correct ? 1 : 0 }));
  const submit = (examId: string, studentId: string, over: Record<string, unknown> = {}) => ({
    examId, studentId, attempt: 0, revision: 1, status: 'submitted', answers: [], startedAt: '2026-12-10T09:00:00.000Z', submittedAt: '2026-12-10T09:30:00.000Z', timeTakenSeconds: 1800, ...over,
  });

  it('scores 7/10, ranks, and re-ranks a second student (the first row gets a new seq)', async () => {
    const { a, s1, s2, examId, qids } = await setup();
    const r1 = await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { answers: answers(qids, 7) }));
    const id1 = examResultId(examId, s1);
    expect(r1).toMatchObject({ status: 'applied', entityId: id1, data: { status: 'submitted', score: '7.00', totalMarks: '10.00', percentage: '70.00', essayState: 'none' } });
    const row1 = await resultRow(a.accessToken, id1);
    expect(row1?.data).toMatchObject({
      id: id1, examId, studentId: s1, source: 'online', attempt: 0, revision: 1, status: 'submitted', score: '7.00', autoScore: '7.00', essayScore: '0.00',
      totalMarks: '10.00', effectiveScore: '7.00', percentage: '70.00', rank: 1, essayState: 'none', essaysTotal: 0, essaysGraded: 0,
      familyVisible: true, familyVisibleAt: expect.any(String), offRoster: false, unknownAnswerIds: [], tabSwitchCount: 0, timeTakenSeconds: 1800,
      startedAt: '2026-12-10T09:00:00.000Z', submittedAt: '2026-12-10T09:30:00.000Z', manualBonus: '0.00', bonus: '0.00', bonusEarned: '0.00',
    });
    const byQuestion = new Map((row1?.data?.answers as { questionId: string; awardedMarks: string }[]).map((x) => [x.questionId, x.awardedMarks]));
    expect(qids.map((q) => byQuestion.get(q))).toEqual([...Array(7).fill('1.00'), ...Array(3).fill('0.00')]);
    expect(JSON.stringify(row1?.data)).not.toContain('correctOptions');

    const r2 = await one(a.accessToken, 'exam_result.submit', submit(examId, s2, { answers: answers(qids, 9) }));
    expect(r2).toMatchObject({ status: 'applied', data: { score: '9.00', percentage: '90.00' } });
    const after1 = await resultRow(a.accessToken, id1);
    const after2 = await resultRow(a.accessToken, examResultId(examId, s2));
    expect(after1?.data?.rank).toBe(2);
    expect(after2?.data?.rank).toBe(1);
    expect(after1!.seq).toBeGreaterThan(row1!.seq);
    const audits = await tdb.owner.query("select data from audit_log where action = 'exam_result.submitted' and entity_id = $1", [id1]);
    expect(audits.rows).toHaveLength(1);
    expect(audits.rows[0].data).toMatchObject({ examId, studentId: s1, after: { score: '7.00', percentage: '70.00', rank: 1, essayState: 'none' } });
  });

  describe('Review Focus 2: a flaky LAN relay', () => {
    it('S3 twice under two command ids, then a stale S2: one stored S3, rev 3 wins; replay; a divergent rev 3 audits once', async () => {
      const { a, s1, examId, qids } = await setup();
      const id = examResultId(examId, s1);
      const s3 = cmd('exam_result.submit', submit(examId, s1, { revision: 3, answers: answers(qids, 8) }));
      const s3b = cmd('exam_result.submit', submit(examId, s1, { revision: 3, answers: answers(qids, 8) }));
      const s2 = cmd('exam_result.submit', submit(examId, s1, { revision: 2, status: 'in_progress', answers: answers(qids, 3), submittedAt: null }));

      expect((await postCommands(app, a.accessToken, [s3])).body.results[0]).toMatchObject({ status: 'applied', data: { status: 'submitted', score: '8.00' } });
      const seq = await lastSeq(a.tenantId);
      const dup = (await postCommands(app, a.accessToken, [s3b])).body.results[0];
      expect(dup).toMatchObject({ status: 'applied', entityId: id, data: { duplicate: true } });
      expect(await lastSeq(a.tenantId)).toBe(seq);
      expect((await postCommands(app, a.accessToken, [s2])).body.results[0]).toMatchObject({ status: 'applied', data: { status: 'submitted', score: '8.00' } });

      const row = await resultRow(a.accessToken, id);
      expect(row?.data).toMatchObject({ status: 'submitted', revision: 3, score: '8.00', percentage: '80.00'  });
      expect((await tdb.owner.query('select id from exam_result_submissions where result_id = $1 order by revision', [id])).rows).toEqual([{ id: s2.commandId }, { id: s3.commandId }]);

      const before = await lastSeq(a.tenantId);
      for (const batch of [[s3], [s3b], [s2]]) {
        expect((await postCommands(app, a.accessToken, batch)).body.results[0]).toMatchObject({ replayed: true });
      }
      expect(await lastSeq(a.tenantId)).toBe(before);

      // A rev-3 resend with different answers is stored; the larger payloadHash wins; one divergent audit.
      const div = cmd('exam_result.submit', submit(examId, s1, { revision: 3, answers: answers(qids, 2) }));
      expect((await postCommands(app, a.accessToken, [div])).body.results[0]).toMatchObject({ status: 'applied' });
      const subs = await tdb.owner.query('select id, payload_hash from exam_result_submissions where result_id = $1 and revision = 3', [id]);
      expect(subs.rows).toHaveLength(2);
      const winner = subs.rows.reduce((x, y) => (x.payload_hash > y.payload_hash ? x : y));
      const final = await resultRow(a.accessToken, id);
      expect(final?.data?.score).toBe(winner.id === div.commandId ? '2.00' : '8.00');
      expect((await tdb.owner.query('select winning_submission_id from exam_results where id = $1', [id])).rows).toEqual([{ winning_submission_id: winner.id }]);
      const divergent = await tdb.owner.query("select data from audit_log where action = 'exam_result.divergent_submission' and entity_id = $1", [id]);
      expect(divergent.rows).toHaveLength(1);
      expect(divergent.rows[0].data).toMatchObject({ attempt: 0, revision: 3, source: 'online' });
    });

    it('every arrival order of {S3, S3 again, S2} gives an identical row', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const bank = await seedQuestions(app, a.accessToken, Array.from({ length: 4 }, () => ({})));
      const examId = await seedExam(app, a.accessToken, { groupId, questions: bank });
      const qids = bank.map((b) => examQuestionId(examId, b));
      const orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]];
      const rows: unknown[] = [];
      for (const order of orders) {
        const sid = await student(a.accessToken, groupId);
        const payloads = [
          submit(examId, sid, { revision: 3, answers: answers(qids, 3) }),
          submit(examId, sid, { revision: 3, answers: answers(qids, 3) }),
          submit(examId, sid, { revision: 2, status: 'in_progress', answers: answers(qids, 1), submittedAt: null }),
        ];
        for (const i of order) expect((await one(a.accessToken, 'exam_result.submit', payloads[i])).status).toBe('applied');
        const r = await tdb.owner.query(
          `select source, attempt, revision, status, answers, unknown_answer_ids, started_at, submitted_at, time_taken_seconds, total_marks, auto_score,
                  essay_score, score, bonus, effective_score, percentage, rank, essay_state, family_visible
           from exam_results where id = $1`,
          [examResultId(examId, sid)],
        );
        rows.push(r.rows[0]);
        expect((await tdb.owner.query('select count(*)::int as n from exam_result_submissions where result_id = $1', [examResultId(examId, sid)])).rows).toEqual([{ n: 2 }]);
      }
      for (const r of rows) expect(r).toEqual(rows[0]);
      expect(rows[0]).toMatchObject({ status: 'submitted', revision: 3, score: '3.00', rank: 1 });
    });
  });

  it('a new winning submission of a family-visible result audits exam_result.grade_changed with before/after', async () => {
    const { a, s1, examId, qids } = await setup();
    const id = examResultId(examId, s1);
    await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { status: 'in_progress', submittedAt: null, answers: answers(qids, 2) }));
    // Not visible yet (in progress): a change is not a grade change.
    await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { revision: 2, answers: answers(qids, 7) }));
    expect((await tdb.owner.query("select count(*)::int as n from audit_log where action = 'exam_result.grade_changed'")).rows).toEqual([{ n: 0 }]);
    await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { revision: 3, answers: answers(qids, 9) }));
    const changed = await tdb.owner.query("select data from audit_log where action = 'exam_result.grade_changed' and entity_id = $1", [id]);
    expect(changed.rows).toHaveLength(1);
    expect(changed.rows[0].data).toMatchObject({
      reason: 'exam_result.submit',
      before: { score: '7.00', percentage: '70.00' },
      after: { score: '9.00', percentage: '90.00' },
      familyVisible: true,
    });
    // M3: rank is reranked after the audit is written, so the audit carries none.
    expect(changed.rows[0].data.before).not.toHaveProperty('rank');
    expect(changed.rows[0].data.after).not.toHaveProperty('rank');
  });

  it('R12: a draft test submission at a higher revision loses to the real run once the exam left draft', async () => {
    const { a, s1, examId, qids } = await setup(undefined, 'draft');
    const id = examResultId(examId, s1);
    // While the exam is draft, the test submission counts (the teacher sees it).
    expect(await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { revision: 9, answers: answers(qids, 10) }))).toMatchObject({ status: 'applied', data: { score: '10.00' } });
    expect((await tdb.owner.query('select exam_status_at_receipt from exam_result_submissions where result_id = $1', [id])).rows).toEqual([{ exam_status_at_receipt: 'draft' }]);
    // Leaving draft drops it: the result is empty again.
    expect(await one(a.accessToken, 'exam.set_status', { examId, status: 'ready' })).toMatchObject({ status: 'applied' });
    expect((await resultRow(a.accessToken, id))?.data).toMatchObject({ status: null, score: '0.00', totalMarks: '0.00', answers: [], familyVisible: false, rank: null });
    expect(await one(a.accessToken, 'exam.set_status', { examId, status: 'running' })).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { revision: 1, answers: answers(qids, 3) }))).toMatchObject({ status: 'applied', data: { score: '3.00' } });
    expect(await one(a.accessToken, 'exam.set_status', { examId, status: 'finished' })).toMatchObject({ status: 'applied' });
    const row = (await resultRow(a.accessToken, id))?.data;
    expect(row).toMatchObject({ revision: 1, score: '3.00', percentage: '30.00', familyVisible: true, rank: 1 });
    const real = await tdb.owner.query("select id from exam_result_submissions where result_id = $1 and exam_status_at_receipt = 'running'", [id]);
    expect((await tdb.owner.query('select winning_submission_id from exam_results where id = $1', [id])).rows).toEqual([{ winning_submission_id: real.rows[0].id }]);
  });

  it('T6-m1: a re-serialised equivalent payload (other offsets, answer order) is a duplicate', async () => {
    const { a, s1, examId, qids } = await setup();
    const first = submit(examId, s1, {
      answers: answers(qids, 4).map((x) => ({ ...x, answeredAt: '2026-12-10T09:10:00.000Z' })),
      tabSwitches: [{ ts: '2026-12-10T09:01:00.000Z', event: 'hidden' }],
    });
    expect(await one(a.accessToken, 'exam_result.submit', first)).toMatchObject({ status: 'applied', data: { score: '4.00' } });
    const seq = await lastSeq(a.tenantId);
    const resent = submit(examId, s1, {
      answers: answers(qids, 4).reverse().map((x) => ({ answeredAt: '2026-12-10T11:10:00+02:00', ...x, questionId: x.questionId.toUpperCase() })),
      startedAt: '2026-12-10T11:00:00+02:00',
      submittedAt: '2026-12-10T09:30:00Z',
      tabSwitches: [{ event: 'hidden', ts: '2026-12-10T10:01:00.000+01:00' }],
    });
    expect(await one(a.accessToken, 'exam_result.submit', resent)).toMatchObject({ status: 'applied', data: { duplicate: true } });
    expect(await lastSeq(a.tenantId)).toBe(seq);
    expect((await tdb.owner.query('select count(*)::int as n from exam_result_submissions')).rows).toEqual([{ n: 1 }]);
  });

  it('T6-m2: offRoster is re-evaluated when the participants change', async () => {
    const { a, examId, qids } = await setup(undefined, 'running');
    const outsider = await student(a.accessToken);
    expect(await one(a.accessToken, 'exam_result.submit', submit(examId, outsider, { answers: answers(qids, 2) }))).toMatchObject({ status: 'applied' });
    expect((await resultRow(a.accessToken, examResultId(examId, outsider)))?.data).toMatchObject({ offRoster: true });
    expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { participantStudentIds: [outsider] } })).toMatchObject({ status: 'applied' });
    expect((await resultRow(a.accessToken, examResultId(examId, outsider)))?.data).toMatchObject({ offRoster: false, score: '2.00' });
    expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { participantStudentIds: [] } })).toMatchObject({ status: 'applied' });
    expect((await resultRow(a.accessToken, examResultId(examId, outsider)))?.data).toMatchObject({ offRoster: true });
  });

  it('blocked with 3 hidden tab switches: tabSwitchCount 3, not ranked, not family visible', async () => {
    const { a, s1, examId, qids } = await setup();
    const tabSwitches = [
      { ts: '2026-12-10T09:01:00.000Z', event: 'hidden' }, { ts: '2026-12-10T09:01:05.000Z', event: 'visible' },
      { ts: '2026-12-10T09:02:00.000Z', event: 'hidden' }, { ts: '2026-12-10T09:02:05.000Z', event: 'visible' },
      { ts: '2026-12-10T09:03:00.000Z', event: 'hidden' },
    ];
    const r = await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { status: 'blocked', blockedReason: 'left_app', tabSwitches, answers: answers(qids, 5) }));
    expect(r).toMatchObject({ status: 'applied', data: { status: 'blocked' } });
    const row = await resultRow(a.accessToken, examResultId(examId, s1));
    expect(row?.data).toMatchObject({ status: 'blocked', blockedReason: 'left_app', tabSwitchCount: 3, tabSwitches, rank: null, familyVisible: false, familyVisibleAt: null });
  });

  it('random selection: 5 of 10 → totalMarks 5.00; an answer outside the set is listed in unknownAnswerIds', async () => {
    const { a, s1, examId, qids } = await setup({ questionsPerStudent: 5 });
    const id = examResultId(examId, s1);
    const r = await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { answers: answers(qids, 10) }));
    expect(r).toMatchObject({ status: 'applied', data: { totalMarks: '5.00', score: '5.00', percentage: '100.00' } });
    const row = await resultRow(a.accessToken, id);
    const unknown = row?.data?.unknownAnswerIds as string[];
    expect(unknown).toHaveLength(5);
    expect(qids).toEqual(expect.arrayContaining(unknown));
  });

  describe('never refuse student work', () => {
    it('a draft exam → applied', async () => {
      const { a, s1, examId, qids } = await setup(undefined, 'draft');
      expect((await tdb.owner.query('select status from exams where id = $1', [examId])).rows).toEqual([{ status: 'draft' }]);
      expect(await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { answers: answers(qids, 1) }))).toMatchObject({ status: 'applied' });
    });

    it('a soft-deleted exam → applied, not family visible; deleting an exam hides its visible results', async () => {
      const { a, s1, s2, examId, qids } = await setup();
      await one(a.accessToken, 'exam_result.submit', submit(examId, s2, { answers: answers(qids, 4) }));
      expect((await resultRow(a.accessToken, examResultId(examId, s2)))?.data).toMatchObject({ familyVisible: true });
      expect(await one(a.accessToken, 'entity.delete', { entity: 'exam', id: examId })).toMatchObject({ status: 'applied' });
      const hidden = await resultRow(a.accessToken, examResultId(examId, s2));
      expect(hidden?.data).toMatchObject({ familyVisible: false, familyVisibleAt: expect.any(String), score: '4.00' });

      expect(await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { answers: answers(qids, 6) }))).toMatchObject({ status: 'applied', data: { score: '6.00' } });
      expect((await resultRow(a.accessToken, examResultId(examId, s1)))?.data).toMatchObject({ familyVisible: false, familyVisibleAt: null });
      // Deleting again is a no-op (no seq).
      const seq = await lastSeq(a.tenantId);
      expect(await one(a.accessToken, 'entity.delete', { entity: 'exam', id: examId })).toMatchObject({ status: 'applied' });
      expect(await lastSeq(a.tenantId)).toBe(seq);
    });

    it('a suspended tenant → applied', async () => {
      const { a, s1, examId, qids } = await setup();
      await tdb.owner.query("update tenants set status = 'suspended' where id = $1", [a.tenantId]);
      expect(await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { answers: answers(qids, 2) }))).toMatchObject({ status: 'applied' });
    });

    it('an off-roster student of the tenant → applied with offRoster true; a participant is on the roster', async () => {
      const { a, examId, qids } = await setup();
      const outsider = await student(a.accessToken);
      const participant = await student(a.accessToken);
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { participantStudentIds: [participant] } })).toMatchObject({ status: 'applied' });
      expect(await one(a.accessToken, 'exam_result.submit', submit(examId, outsider, { answers: answers(qids, 2) }))).toMatchObject({ status: 'applied' });
      expect((await resultRow(a.accessToken, examResultId(examId, outsider)))?.data).toMatchObject({ offRoster: true });
      expect(await one(a.accessToken, 'exam_result.submit', submit(examId, participant, { answers: answers(qids, 2) }))).toMatchObject({ status: 'applied' });
      expect((await resultRow(a.accessToken, examResultId(examId, participant)))?.data).toMatchObject({ offRoster: false });
    });

    it('a soft-deleted student → applied', async () => {
      const { a, s1, examId, qids } = await setup();
      await one(a.accessToken, 'entity.delete', { entity: 'student', id: s1 });
      expect(await one(a.accessToken, 'exam_result.submit', submit(examId, s1, { answers: answers(qids, 2) }))).toMatchObject({ status: 'applied' });
    });
  });

  describe('rejections', () => {
    it('a tenant-B student or exam → not_found, byte-identical to a random uuid', async () => {
      const { a, s1, examId } = await setup();
      const b = await signupTeacher(app, 'b@mail.com');
      const sb = await student(b.accessToken);
      const gb = await seedGroup(app, b.accessToken);
      const eb = await seedExam(app, b.accessToken, { groupId: gb });
      const strip = (r: { message?: string; code?: string; status: string }) => ({ status: r.status, code: r.code, message: r.message });
      const cross = strip(await one(a.accessToken, 'exam_result.submit', submit(examId, sb)));
      const random = strip(await one(a.accessToken, 'exam_result.submit', submit(examId, randomUUID())));
      expect(cross).toEqual({ status: 'rejected', code: 'not_found', message: expect.any(String) });
      expect(cross).toEqual(random);
      const crossExam = strip(await one(a.accessToken, 'exam_result.submit', submit(eb, s1)));
      const randomExam = strip(await one(a.accessToken, 'exam_result.submit', submit(randomUUID(), s1)));
      expect(crossExam).toEqual({ status: 'rejected', code: 'not_found', message: expect.any(String) });
      expect(crossExam).toEqual(randomExam);
      expect((await tdb.owner.query('select count(*)::int as n from exam_results')).rows).toEqual([{ n: 0 }]);
    });

    it('schema limits → validation_failed (incl. attempt 21 and duplicate questionIds)', async () => {
      const { a, s1, examId, qids } = await setup();
      const dupAnswers = [{ questionId: qids[0], selectedOption: 1 }, { questionId: qids[0], selectedOption: 0 }];
      for (const bad of [
        { attempt: 21 }, { attempt: -1 }, { revision: 1_000_001 }, { status: 'done' }, { answers: dupAnswers }, { timeTakenSeconds: 86_401 },
        { blockedReason: 'x'.repeat(301) }, { startedAt: 'yesterday' }, { answers: [{ questionId: qids[0], selectedOption: 6 }] },
        { answers: [{ questionId: qids[0], numericAnswer: '1'.repeat(41) }] }, { answers: [{ questionId: qids[0], textAnswer: 'x'.repeat(5001) }] },
        { answers: [{ questionId: qids[0], photoIds: Array.from({ length: 11 }, () => randomUUID()) }] },
        { tabSwitches: [{ ts: '2026-12-10T09:00:00.000Z', event: 'blur' }] }, { extra: true },
        { answers: Array.from({ length: 301 }, () => ({ questionId: randomUUID() })) },
      ]) {
        expect(await one(a.accessToken, 'exam_result.submit', submit(examId, s1, bad))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
      }
    });

    it('a role without run_exams → forbidden', async () => {
      const { a, s1, examId } = await setup();
      const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier' });
      expect(await one(cashier, 'exam_result.submit', submit(examId, s1))).toMatchObject({ status: 'rejected', code: 'forbidden' });
      const runner = await staffSession(app, a.accessToken, { email: 'r@mail.com', role: 'cashier', permissions: ['run_exams'] });
      expect(await one(runner, 'exam_result.submit', submit(examId, s1))).toMatchObject({ status: 'applied' });
    });
  });

  it('the exam_results feed requires view_results', async () => {
    const { a, s1, examId } = await setup();
    await one(a.accessToken, 'exam_result.submit', submit(examId, s1));
    const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier' });
    expect((await feedAll(app, cashier)).changes.some((c) => c.entity === 'exam_results')).toBe(false);
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
    expect((await feedAll(app, assistant)).changes.some((c) => c.entity === 'exam_results')).toBe(true);
  });
});
