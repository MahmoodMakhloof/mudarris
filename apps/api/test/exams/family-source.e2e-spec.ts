import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import type { Kysely, KyselyPlugin } from 'kysely';
import request from 'supertest';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { KYSELY } from '../../src/db/kysely';
import type { DB } from '../../src/db/schema';
import { examQuestionId } from '../../src/exams/exam-ids';
import { ExamResults } from '../../src/exams/exam-results.service';
import { paperModelSeed } from '../../src/exams/question-set';
import { FamilyReadService } from '../../src/family/family-read.service';
import { AMOUNT_KEYS } from '../../src/family/views/money.student';
import { MemoryObjectStore } from '../../src/storage/memory-object-store';
import { OBJECT_STORE } from '../../src/storage/object-store';
import { withTenant } from '../../src/tenancy/with-tenant';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, feedAll, mcqSpec, numericSpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { amountLeaks, deepKeys, familyGet, familyToken } from '../support/family';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const CARD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD_ALPHABET[Math.floor(Math.random() * CARD_ALPHABET.length)]).join('');
const HOUR = 3_600_000;
/** Staff internals of ResultView that must never reach a family body (T7-m4). */
const STAFF_KEYS = [
  'approvedBy', 'approvedAt', 'tabSwitches', 'tabSwitchCount', 'winningSubmissionId', 'approvedSubmissionId', 'gradedBy', 'feedback', 'offRoster',
  'blockedReason', 'revision', 'attempt', 'source', 'familyVisible', 'familyVisibleAt', 'unknownAnswerIds', 'manualBonus', 'autoScore', 'essayScore',
  'rank', 'essaysTotal', 'essaysGraded', 'selectedOption', 'textAnswer', 'numericAnswer', 'photoIds', 'correctOptions', 'acceptedAnswers', 'text',
];

/** The Phase 2c FAMILY_EXAMS_SOURCE (R1): real results through the ExamFamilyReads gate. */
describe('family exams over ExamFamilyReads', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let nowMs = Date.parse('2026-12-10T10:20:00Z');
  const store = new MemoryObjectStore(() => nowMs);

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, {
      overrides: [
        { token: CLOCK, value: () => nowMs },
        { token: OBJECT_STORE, value: store },
      ],
    }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    nowMs = Date.parse('2026-12-10T10:20:00Z');
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const one = async (token: string, type: string, payload: object) => {
    const r = (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
    expect(r).toMatchObject({ status: 'applied' });
    return r;
  };
  const student = async (token: string, groupId: string) => {
    const id = randomUUID();
    await one(token, 'student.create', { id, cardCode: cardCode(), name: 'S', groupId });
    return id;
  };
  const submit = (examId: string, studentId: string, answers: object[], submittedAt = '2026-12-10T09:30:00.000Z') => ({
    examId, studentId, attempt: 0, revision: 1, status: 'submitted', answers, startedAt: '2026-12-10T09:00:00.000Z', submittedAt,
  });

  /**
   * Exam M: 4 one-mark MCQs (key 1), sid gets 3 → 75.00. Exam E: 2 one-mark MCQs + a 2-mark essay with a photo,
   * submitted later; pending until graded and approved.
   */
  async function world() {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const sid = await student(a.accessToken, groupId);
    const other = await student(a.accessToken, groupId);
    const mBank = await seedQuestions(app, a.accessToken, Array.from({ length: 4 }, () => mcqSpec()));
    const examM = await seedExam(app, a.accessToken, { groupId, questions: mBank, status: 'finished', title: 'Algebra' });
    const mq = mBank.map((b) => examQuestionId(examM, b));
    await one(a.accessToken, 'exam_result.submit', submit(examM, sid, mq.map((questionId, i) => ({ questionId, selectedOption: i < 3 ? 1 : 0 }))));
    await one(a.accessToken, 'exam_result.submit', submit(examM, other, mq.map((questionId) => ({ questionId, selectedOption: 1 }))));

    const eBank = await seedQuestions(app, a.accessToken, [mcqSpec(), mcqSpec(), essaySpec({ defaultMarks: '2.00' })]);
    const examE = await seedExam(app, a.accessToken, { groupId, questions: eBank, status: 'finished', title: 'Essay exam' });
    const eq = eBank.map((b) => examQuestionId(examE, b));
    const photoId = randomUUID();
    await one(
      a.accessToken,
      'exam_result.submit',
      submit(
        examE,
        sid,
        [{ questionId: eq[0], selectedOption: 1 }, { questionId: eq[1], selectedOption: 2 }, { questionId: eq[2], textAnswer: 'because', photoIds: [photoId] }],
        '2026-12-10T10:00:00.000Z',
      ),
    );
    return { a, groupId, sid, other, examM, examE, eq, photoId };
  }

  async function approveEssay(w: Awaited<ReturnType<typeof world>>) {
    await one(w.a.accessToken, 'essay.grade', { examId: w.examE, studentId: w.sid, questionId: w.eq[2], marks: '1.50', feedback: 'Show the steps.' });
    await one(w.a.accessToken, 'exam_result.approve', { examId: w.examE, studentIds: [w.sid] });
  }

  it('lists only family-visible results in the family shape; a pending essay stays hidden until approved', async () => {
    const w = await world();
    const t = await familyToken(app, w.a.accessToken, w.sid, 'parent');
    const before = await familyGet(app, t, '/family/exams').expect(200);
    expect(before.body.items).toEqual([
      {
        examId: w.examM, title: 'Algebra', subject: 'Math', examDate: '2026-12-10', status: 'graded',
        score: '3.00', totalMarks: '4.00', percent: 75, submittedAt: '2026-12-10T09:30:00.000Z',
      },
    ]);
    expect(before.body.trend).toEqual([{ examId: w.examM, title: 'Algebra', date: '2026-12-10', percent: 75 }]);
    expect((await familyGet(app, t, `/family/exams/${w.examE}`)).status).toBe(404);

    await approveEssay(w);
    const after = await familyGet(app, t, '/family/exams').expect(200);
    expect(after.body.items.map((x: { examId: string }) => x.examId)).toEqual([w.examE, w.examM]);
    expect(after.body.items[0]).toMatchObject({ status: 'graded', score: '2.50', totalMarks: '4.00', percent: 62.5 });
    expect(after.body.trend).toEqual([
      { examId: w.examM, title: 'Algebra', date: '2026-12-10', percent: 75 },
      { examId: w.examE, title: 'Essay exam', date: '2026-12-10', percent: 62.5 },
    ]);

    const home = await familyGet(app, t, '/family/home').expect(200);
    expect(home.body.latestExam).toEqual(after.body.items[0]);
  });

  it('detail: numbered answers with kind/correct/marks/maxMarks and signed photo URLs; never staff internals or answer keys', async () => {
    const w = await world();
    await approveEssay(w);
    for (const scope of ['parent', 'student'] as const) {
      const t = await familyToken(app, w.a.accessToken, w.sid, scope);
      const d = await familyGet(app, t, `/family/exams/${w.examE}`).expect(200);
      expect(d.body).toMatchObject({ examId: w.examE, title: 'Essay exam', status: 'graded', score: '2.50', totalMarks: '4.00', percent: 62.5 });
      expect(d.body.answers).toEqual([
        { questionId: w.eq[0], number: 1, kind: 'mcq', answered: true, correct: true, marks: '1.00', maxMarks: '1.00', note: null },
        { questionId: w.eq[1], number: 2, kind: 'mcq', answered: true, correct: false, marks: '0.00', maxMarks: '1.00', note: null },
        { questionId: w.eq[2], number: 3, kind: 'essay', answered: true, correct: false, marks: '1.50', maxMarks: '2.00', note: 'Show the steps.' },
      ]);
      expect(d.body.gradedPaperUrls).toHaveLength(1);
      expect(d.body.gradedPaperUrls[0]).toContain(w.photoId);
      for (const body of [d.body, (await familyGet(app, t, '/family/exams').expect(200)).body, (await familyGet(app, t, '/family/home').expect(200)).body]) {
        expect(deepKeys(body).filter((k) => STAFF_KEYS.includes(k))).toEqual([]);
      }
      if (scope === 'student') {
        expect(amountLeaks(d.body, AMOUNT_KEYS, { rootIsExam: true })).toEqual([]);
        expect(amountLeaks((await familyGet(app, t, '/family/exams')).body, AMOUNT_KEYS, { rootIsExam: true })).toEqual([]);
        expect(amountLeaks((await familyGet(app, t, '/family/home')).body, AMOUNT_KEYS)).toEqual([]);
      }
    }
  });

  describe('the answers are the paper the student had', () => {
    type Row = { questionId: string; number: number; answered: boolean; correct: boolean | null; marks: string; note: string | null };
    const answersOf = async (token: string, sid: string, examId: string): Promise<Row[]> =>
      (await familyGet(app, await familyToken(app, token, sid, 'student'), `/family/exams/${examId}`).expect(200)).body.answers;

    it('in each student\'s own order, numbered from 1, the blank questions included', async () => {
      const w = await world();
      const bank = await seedQuestions(app, w.a.accessToken, Array.from({ length: 6 }, () => mcqSpec()));
      const examId = await seedExam(app, w.a.accessToken, { groupId: w.groupId, questions: bank, status: 'finished', settings: { shuffleQuestions: true } });
      const qs = bank.map((b) => examQuestionId(examId, b));
      const results = app.get(ExamResults);
      const order = (studentId: string) =>
        withTenant(app.get<Kysely<DB>>(KYSELY), w.a.tenantId, async (trx) => (await results.studentSet(trx, examId, studentId, 0)).set.questionIds);
      for (const sid of [w.sid, w.other]) {
        await one(w.a.accessToken, 'exam_result.submit', submit(examId, sid, [{ questionId: qs[0], selectedOption: 1 }, { questionId: qs[1], selectedOption: 0 }]));
        const rows = await answersOf(w.a.accessToken, sid, examId);
        expect(rows.map((r) => r.questionId)).toEqual(await order(sid));
        expect(rows.map((r) => r.number)).toEqual([1, 2, 3, 4, 5, 6]);
        const by = new Map(rows.map((r) => [r.questionId, r]));
        expect(by.get(qs[0])).toMatchObject({ answered: true, correct: true, marks: '1.00' });
        expect(by.get(qs[1])).toMatchObject({ answered: true, correct: false, marks: '0.00' });
        for (const q of qs.slice(2)) expect(by.get(q)).toMatchObject({ answered: false, correct: false, marks: '0.00', note: null });
      }
      expect(await order(w.sid)).not.toEqual(await order(w.other));
    });

    it('a paper: an essay marked by hand has its mark and note, and a typed mark shows only what was entered', async () => {
      const w = await world();
      const bank = await seedQuestions(app, w.a.accessToken, [mcqSpec(), numericSpec(), essaySpec({ defaultMarks: '2.00' })]);
      const examId = await seedExam(app, w.a.accessToken, { groupId: w.groupId, questions: bank, kind: 'paper', status: 'finished' });
      const qs = bank.map((b) => examQuestionId(examId, b));
      await one(w.a.accessToken, 'exam_result.record_paper', { examId, studentId: w.sid, answers: [{ questionId: qs[1], numericMarkedCorrect: true }] });
      await one(w.a.accessToken, 'essay.grade', { examId, studentId: w.sid, questionId: qs[2], marks: '2.00', feedback: 'Good.' });
      await one(w.a.accessToken, 'exam_result.approve', { examId, studentIds: [w.sid] });
      expect(await answersOf(w.a.accessToken, w.sid, examId)).toEqual([
        { questionId: qs[0], number: 1, kind: 'mcq', answered: false, correct: false, marks: '0.00', maxMarks: '1.00', note: null },
        { questionId: qs[1], number: 2, kind: 'numeric', answered: true, correct: true, marks: '1.00', maxMarks: '1.00', note: null },
        { questionId: qs[2], number: 3, kind: 'essay', answered: true, correct: true, marks: '2.00', maxMarks: '2.00', note: 'Good.' },
      ]);

      const plain = await seedExam(app, w.a.accessToken, { groupId: w.groupId, questions: bank.slice(0, 2), kind: 'paper', status: 'finished' });
      const typed = (studentId: string, answers: object[]) =>
        one(w.a.accessToken, 'exam_result.record_paper', { examId: plain, studentId, answers, overrideScore: '1.50' });
      await typed(w.sid, []);
      await typed(w.other, [{ questionId: examQuestionId(plain, bank[1]), numericMarkedCorrect: true }]);
      expect(await answersOf(w.a.accessToken, w.sid, plain)).toEqual([]);
      expect(await answersOf(w.a.accessToken, w.other, plain)).toMatchObject([{ number: 2, correct: true }]);
    });

    it('a photocopied model has its own order, and is refused where students get different questions', async () => {
      const w = await world();
      const bank = await seedQuestions(app, w.a.accessToken, Array.from({ length: 6 }, () => mcqSpec()));
      const paper = (settings: object) =>
        seedExam(app, w.a.accessToken, { groupId: w.groupId, questions: bank, kind: 'paper', status: 'finished', settings: { shuffleQuestions: true, ...settings } });
      const examId = await paper({});
      const answers = [{ questionId: examQuestionId(examId, bank[0]), selectedOption: 1 }];
      await one(w.a.accessToken, 'exam_result.record_paper', { examId, studentId: w.sid, answers, model: 2 });
      await one(w.a.accessToken, 'exam_result.record_paper', { examId, studentId: w.other, answers });
      const order = (id: string) =>
        withTenant(app.get<Kysely<DB>>(KYSELY), w.a.tenantId, async (trx) => (await app.get(ExamResults).studentSet(trx, examId, id, 0)).set.questionIds);
      expect((await answersOf(w.a.accessToken, w.sid, examId)).map((r) => r.questionId)).toEqual(await order(paperModelSeed(examId, 2)));
      expect((await answersOf(w.a.accessToken, w.other, examId)).map((r) => r.questionId)).toEqual(await order(w.other));
      const feed = await feedAll(app, w.a.accessToken);
      const model = (studentId: string) => feed.changes.filter((c) => c.entity === 'exam_results' && c.data?.studentId === studentId && c.data?.examId === examId).pop()?.data?.paperModel;
      expect([model(w.sid), model(w.other)]).toEqual([2, null]);

      const subset = await paper({ questionsPerStudent: 4 });
      const r = await postCommands(app, w.a.accessToken, [cmd('exam_result.record_paper', { examId: subset, studentId: w.sid, answers: [], model: 1 })]);
      expect(r.body.results[0]).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    });

    it('a cancelled question gives its marks to a student who left it blank', async () => {
      const w = await world();
      const bank = await seedQuestions(app, w.a.accessToken, [mcqSpec(), mcqSpec()]);
      const examId = await seedExam(app, w.a.accessToken, { groupId: w.groupId, questions: bank, status: 'finished' });
      const qs = bank.map((b) => examQuestionId(examId, b));
      await one(w.a.accessToken, 'exam_result.submit', submit(examId, w.sid, [{ questionId: qs[0], selectedOption: 1 }]));
      await one(w.a.accessToken, 'exam.regrade', { examId, questionId: qs[1], action: 'cancel' });
      expect(await answersOf(w.a.accessToken, w.sid, examId)).toMatchObject([
        { number: 1, answered: true, correct: true, marks: '1.00' },
        { number: 2, answered: false, correct: true, marks: '1.00' },
      ]);
    });
  });

  it("another student's exam and a tenant-B exam id are 404 not_found, byte-identical to a random uuid", async () => {
    const w = await world();
    const t = await familyToken(app, w.a.accessToken, w.other, 'parent');
    const own = await familyGet(app, t, `/family/exams/${w.examM}`).expect(200);
    expect(own.body.score).toBe('4.00');
    const hidden = await familyGet(app, t, `/family/exams/${w.examE}`);
    const random = await familyGet(app, t, `/family/exams/${randomUUID()}`);
    expect(hidden.status).toBe(404);
    expect(hidden.text).toBe(random.text);
    const b = await signupTeacher(app, 'b@mail.com');
    const bGroup = await seedGroup(app, b.accessToken);
    const bs = await student(b.accessToken, bGroup);
    const tb = await familyToken(app, b.accessToken, bs, 'parent');
    const cross = await familyGet(app, tb, `/family/exams/${w.examM}`);
    expect(cross.status).toBe(404);
    expect(cross.text).toBe(random.text);
    expect((await familyGet(app, tb, '/family/exams').expect(200)).body).toEqual({ items: [], trend: [] });
  });

  it('a deleted exam is no longer family-visible (the shared gate)', async () => {
    const w = await world();
    const t = await familyToken(app, w.a.accessToken, w.sid, 'parent');
    await one(w.a.accessToken, 'entity.delete', { entity: 'exam', id: w.examM });
    expect((await familyGet(app, t, '/family/exams').expect(200)).body.items).toEqual([]);
    expect((await familyGet(app, t, `/family/exams/${w.examM}`)).status).toBe(404);
  });

  it('limit and the exclusive before cursor page newest first', async () => {
    const w = await world();
    await approveEssay(w);
    const t = await familyToken(app, w.a.accessToken, w.sid, 'parent');
    const p1 = await familyGet(app, t, '/family/exams?limit=1').expect(200);
    expect(p1.body.items.map((x: { examId: string }) => x.examId)).toEqual([w.examE]);
    const p2 = await familyGet(app, t, `/family/exams?limit=1&before=${encodeURIComponent(p1.body.items[0].submittedAt)}`).expect(200);
    expect(p2.body.items.map((x: { examId: string }) => x.examId)).toEqual([w.examM]);
    const p3 = await familyGet(app, t, `/family/exams?limit=1&before=${encodeURIComponent(p2.body.items[0].submittedAt)}`).expect(200);
    expect(p3.body.items).toEqual([]);
  });

  it('a page never ends inside a tie: two paper results released in one batch share shownAt', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const sid = await student(a.accessToken, groupId);
    const exams: string[] = [];
    const batch = [];
    for (let i = 0; i < 3; i++) {
      const bank = await seedQuestions(app, a.accessToken, [mcqSpec()]);
      const examId = await seedExam(app, a.accessToken, { groupId, questions: bank, kind: 'paper', status: 'finished', title: `Paper ${i}` });
      exams.push(examId);
      batch.push(cmd('exam_result.record_paper', { examId, studentId: sid, answers: [{ questionId: examQuestionId(examId, bank[0]), selectedOption: 1 }] }));
    }
    // One /sync/commands batch: the first result alone, then the other two in one batch (same now()).
    expect((await postCommands(app, a.accessToken, [batch[0]])).body.results[0]).toMatchObject({ status: 'applied' });
    const r = (await postCommands(app, a.accessToken, batch.slice(1))).body.results;
    expect(r.map((x: { status: string }) => x.status)).toEqual(['applied', 'applied']);
    const t = await familyToken(app, a.accessToken, sid, 'parent');
    const all = (await familyGet(app, t, '/family/exams').expect(200)).body.items as { examId: string; submittedAt: string }[];
    expect(all).toHaveLength(3);
    expect(all[0].submittedAt).toBe(all[1].submittedAt);

    const seen: string[] = [];
    const pages: number[] = [];
    let before: string | undefined;
    for (let guard = 0; guard < 5; guard++) {
      const q = before ? `?limit=1&before=${encodeURIComponent(before)}` : '?limit=1';
      const items = (await familyGet(app, t, `/family/exams${q}`).expect(200)).body.items as { examId: string; submittedAt: string }[];
      if (items.length === 0) break;
      pages.push(items.length);
      seen.push(...items.map((x) => x.examId));
      before = items[items.length - 1].submittedAt;
    }
    expect(pages).toEqual([2, 1]);
    expect([...seen].sort()).toEqual([...exams].sort());
    expect(new Set(seen).size).toBe(3);
  });

  it('no query per exam: /family/exams and /family/home cost the same with 1 or 2 visible exams', async () => {
    const w = await world();
    const t = await familyToken(app, w.a.accessToken, w.sid, 'parent');
    const reads = app.get(FamilyReadService) as unknown as { db: { withPlugin(p: KyselyPlugin): unknown } };
    const original = reads.db;
    let n = 0;
    const plugin: KyselyPlugin = {
      transformQuery: (args) => {
        n++;
        return args.node;
      },
      transformResult: (args) => Promise.resolve(args.result),
    };
    const cost = async (path: string) => {
      reads.db = original.withPlugin(plugin) as typeof original;
      n = 0;
      await familyGet(app, t, path).expect(200);
      reads.db = original;
      return n;
    };
    const before = [await cost('/family/exams'), await cost('/family/home')];
    await approveEssay(w);
    expect((await familyGet(app, t, '/family/exams').expect(200)).body.items).toHaveLength(2);
    expect([await cost('/family/exams'), await cost('/family/home')]).toEqual(before);
  });

  describe('R1: signed URLs are stable within the hour, so the body ETag is too', () => {
    it('two reads inside one hour bucket: identical body and ETag (304); the URL is valid ≥ 300 s after the read', async () => {
      const w = await world();
      await approveEssay(w);
      const t = await familyToken(app, w.a.accessToken, w.sid, 'parent');
      await store.put(`t/${w.a.tenantId}/exams/${w.examE}/answers/${w.sid}/${w.photoId}`, Buffer.from('jpg'), 'image/jpeg');
      nowMs = Date.parse('2026-12-10T10:00:00.000Z');
      const r1 = await familyGet(app, t, `/family/exams/${w.examE}`).expect(200);
      nowMs = Date.parse('2026-12-10T10:59:59.999Z');
      const r2 = await familyGet(app, t, `/family/exams/${w.examE}`).expect(200);
      expect(r2.body).toEqual(r1.body);
      expect(r2.headers.etag).toBe(r1.headers.etag);
      expect((await familyGet(app, t, `/family/exams/${w.examE}`, { 'If-None-Match': r1.headers.etag })).status).toBe(304);
      // Read at 10:59:59.999: the URL still works 300 s later, and expires after 11:05.
      nowMs += 300_000;
      expect((await store.fetch(r2.body.gradedPaperUrls[0], { method: 'GET' })).status).toBe(200);
      nowMs = Date.parse('2026-12-10T11:05:00.001Z');
      expect(await store.fetch(r2.body.gradedPaperUrls[0], { method: 'GET' })).toMatchObject({ status: 403, code: 'expired' });
    });

    it('the bucket boundary re-signs: a new URL and a new ETag at the top of the hour', async () => {
      const w = await world();
      await approveEssay(w);
      const t = await familyToken(app, w.a.accessToken, w.sid, 'parent');
      nowMs = Date.parse('2026-12-10T10:59:59.999Z');
      const r1 = await familyGet(app, t, `/family/exams/${w.examE}`).expect(200);
      nowMs += 1;
      const r2 = await familyGet(app, t, `/family/exams/${w.examE}`, { 'If-None-Match': r1.headers.etag });
      expect(r2.status).toBe(200);
      expect(r2.headers.etag).not.toBe(r1.headers.etag);
      expect(r2.body.gradedPaperUrls[0]).not.toBe(r1.body.gradedPaperUrls[0]);
      expect({ ...r2.body, gradedPaperUrls: [] }).toEqual({ ...r1.body, gradedPaperUrls: [] });
      nowMs += HOUR - 1;
      expect((await familyGet(app, t, `/family/exams/${w.examE}`, { 'If-None-Match': r2.headers.etag })).status).toBe(304);
    });
  });

  it('staff read-urls for answer photos still sign with the plain 300 s TTL', async () => {
    const w = await world();
    const r = await request(app.getHttpServer())
      .post(`/exams/${w.examE}/answer-photos/read-urls`)
      .set({ Authorization: `Bearer ${w.a.accessToken}` })
      .send({ items: [{ studentId: w.sid, photoId: w.photoId }] });
    expect(r.status).toBe(200);
    expect(Date.parse(r.body.items[0].expiresAt) - nowMs).toBeLessThanOrEqual(300_000);
  });
});
