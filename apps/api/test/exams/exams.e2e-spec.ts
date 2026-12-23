import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { loadEnv } from '../../src/config/env';
import { examQuestionId, examResultId } from '../../src/exams/exam-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, feedAll, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const CARD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD_ALPHABET[Math.floor(Math.random() * CARD_ALPHABET.length)]).join('');

describe('exams', () => {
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
  const student = async (token: string) => {
    const id = randomUUID();
    const r = await one(token, 'student.create', { id, cardCode: cardCode(), name: 'S' });
    if (r.status !== 'applied') throw new Error(JSON.stringify(r));
    return id;
  };
  const userId = async (email: string) => (await tdb.owner.query('select id from staff_users where email = $1', [email])).rows[0].id as string;
  const examRow = async (token: string, id: string) => (await feedAll(app, token)).changes.find((c) => c.entity === 'exams' && c.id === id);
  const base = (groupId: string, over: object = {}) => ({
    id: randomUUID(), kind: 'online', groupId, title: 'Algebra quiz', subject: 'Math', examDate: '2026-12-10', durationMinutes: 45, ...over,
  });

  it('catalog: exams is synced, exam_questions is not and has no change-feed trigger', async () => {
    const { rows } = await tdb.owner.query(
      `select c.relname, exists (select 1 from pg_trigger t join pg_proc p on p.oid = t.tgfoid
                                where t.tgrelid = c.oid and p.proname = 'record_sync_change') as feed
       from pg_class c where c.relname in ('exams', 'exam_questions') order by c.relname`,
    );
    expect(rows).toEqual([{ relname: 'exam_questions', feed: false }, { relname: 'exams', feed: true }]);
  });

  describe('exam.create', () => {
    it('creates with defaults; the feed carries the camelCased row without tenantId', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const p = base(g, { term: 'term1' });
      expect(await one(a.accessToken, 'exam.create', p)).toMatchObject({ status: 'applied', entityId: p.id });
      const row = await examRow(a.accessToken, p.id);
      expect(row?.data).toEqual({
        id: p.id, groupId: g, kind: 'online', title: 'Algebra quiz', subject: 'Math', term: 'term1', examDate: '2026-12-10', durationMinutes: 45,
        shuffleQuestions: false, shuffleOptions: false, allowBack: true, questionsPerStudent: null, essaysPerStudent: null,
        participantStudentIds: [], smartStudents: [], bonusStudentIds: [], showWrongAnswersStudentIds: [], essayGraders: [],
        status: 'draft', questionsHash: null, essaysHash: null, questionCount: 0, essayCount: 0, bonusCount: 0, marksPool: '0.00', paperTotal: null,
        createdAt: expect.any(String), updatedAt: expect.any(String),
      });
      expect((await tdb.owner.query("select action from audit_log where entity_id = $1", [p.id])).rows).toEqual([{ action: 'exam.created' }]);
      expect(await one(a.accessToken, 'exam.create', p)).toMatchObject({ status: 'rejected', code: 'already_exists' });
    });

    it('a tenant-B participant -> not_found; an assistant staff id in essayGraders -> applied', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const b = await signupTeacher(app, 'b@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const sb = await student(b.accessToken);
      const sa = await student(a.accessToken);
      expect(await one(a.accessToken, 'exam.create', base(g, { settings: { participantStudentIds: [sb] } }))).toMatchObject({ status: 'rejected', code: 'not_found' });
      expect(await one(a.accessToken, 'exam.create', base(g, { settings: { smartStudents: [{ studentId: sb, hardCount: 2 }] } }))).toMatchObject({ code: 'not_found' });
      expect(await one(a.accessToken, 'exam.create', base(g, { settings: { essayGraders: [{ staffId: b.userId, questionIds: [] }] } }))).toMatchObject({ code: 'not_found' });
      await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
      const assistantId = await userId('as@mail.com');
      const p = base(g, {
        settings: {
          participantStudentIds: [sa], bonusStudentIds: [sa], smartStudents: [{ studentId: sa, hardCount: null }], showWrongAnswersStudentIds: [sa],
          essayGraders: [{ staffId: assistantId, questionIds: [randomUUID()] }], shuffleQuestions: true, questionsPerStudent: 5, essaysPerStudent: 0,
        },
      });
      expect(await one(a.accessToken, 'exam.create', p)).toMatchObject({ status: 'applied' });
      const row = await examRow(a.accessToken, p.id);
      expect(row?.data).toMatchObject({ participantStudentIds: [sa], essayGraders: [{ staffId: assistantId }], shuffleQuestions: true, questionsPerStudent: 5, essaysPerStudent: 0 });
    });

    it('group must be the tenant\'s and not deleted; validation limits', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const b = await signupTeacher(app, 'b@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const gb = await seedGroup(app, b.accessToken);
      expect(await one(a.accessToken, 'exam.create', base(gb))).toMatchObject({ code: 'not_found' });
      expect(await one(a.accessToken, 'exam.create', base(randomUUID()))).toMatchObject({ code: 'not_found' });
      const sa = await student(a.accessToken);
      for (const bad of [
        { durationMinutes: 0 }, { durationMinutes: 601 }, { title: '' }, { title: 'x'.repeat(201) }, { examDate: '2026-02-30' }, { kind: 'quiz' },
        { settings: { questionsPerStudent: 0 } }, { settings: { essaysPerStudent: -1 } }, { settings: { participantStudentIds: [sa, sa] } },
        { settings: { essayGraders: Array.from({ length: 21 }, () => ({ staffId: randomUUID(), questionIds: [] })) } },
        { settings: { smartStudents: [{ studentId: sa, hardCount: 301 }] } }, { settings: { nope: true } },
      ]) {
        expect(await one(a.accessToken, 'exam.create', base(g, bad))).toMatchObject({ code: 'validation_failed' });
      }
      await one(a.accessToken, 'entity.delete', { entity: 'group', id: g });
      expect(await one(a.accessToken, 'exam.create', base(g))).toMatchObject({ code: 'not_found' });
    });
  });

  describe('exam.set_questions', () => {
    it('snapshots 3 questions: counts, marksPool, 64-hex hash; re-setting the same list adds no seq', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const qs = await seedQuestions(app, a.accessToken, [{}, {}, {}]);
      const examId = await seedExam(app, a.accessToken, { groupId: g });
      const set = { examId, questions: qs.map((id) => ({ bankQuestionId: id })) };
      expect(await one(a.accessToken, 'exam.set_questions', set)).toMatchObject({ status: 'applied', entityId: examId });
      const first = await examRow(a.accessToken, examId);
      expect(first?.data).toMatchObject({ questionCount: 3, essayCount: 0, bonusCount: 0, marksPool: '3.00', essaysHash: null });
      expect(first?.data?.questionsHash).toMatch(/^[0-9a-f]{64}$/);
      const used = await tdb.owner.query('select times_used from question_bank where id = any($1) order by id', [qs]);
      expect(used.rows).toEqual([{ times_used: 1 }, { times_used: 1 }, { times_used: 1 }]);
      const rows = await tdb.owner.query('select position, bank_question_id, marks from exam_questions where exam_id = $1 order by position', [examId]);
      expect(rows.rows.map((r) => r.bank_question_id)).toEqual(qs);

      // R9: read the head first, then re-set the same list.
      const head = (await feedAll(app, a.accessToken)).next;
      expect(await one(a.accessToken, 'exam.set_questions', set)).toMatchObject({ status: 'applied' });
      const after = await feedAll(app, a.accessToken);
      expect(after.next).toBe(head);
      const again = after.changes.find((c) => c.entity === 'exams' && c.id === examId);
      expect(again?.data?.questionsHash).toBe(first?.data?.questionsHash);
      expect(again?.data?.updatedAt).toBe(first?.data?.updatedAt);
      expect((await tdb.owner.query('select times_used from question_bank where id = $1', [qs[0]])).rows).toEqual([{ times_used: 1 }]);
    });

    it('marks override, bonus, essays; audit records ids and hash, never content', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const [m1, m2, e1] = await seedQuestions(app, a.accessToken, [{ text: 'AUDIT-STEM' }, { defaultMarks: '2.5' }, essaySpec({ defaultMarks: '4.00' })]);
      const examId = await seedExam(app, a.accessToken, { groupId: g });
      expect(
        await one(a.accessToken, 'exam.set_questions', {
          examId,
          questions: [{ bankQuestionId: m1, marks: '3' }, { bankQuestionId: m2, bonus: true }, { bankQuestionId: e1 }],
        }),
      ).toMatchObject({ status: 'applied' });
      const row = await examRow(a.accessToken, examId);
      expect(row?.data).toMatchObject({ questionCount: 3, essayCount: 1, bonusCount: 1, marksPool: '7.00' });
      expect(row?.data?.essaysHash).toMatch(/^[0-9a-f]{64}$/);
      const marks = await tdb.owner.query('select marks, is_bonus from exam_questions where exam_id = $1 order by position', [examId]);
      expect(marks.rows).toEqual([{ marks: '3.00', is_bonus: false }, { marks: '2.50', is_bonus: true }, { marks: '4.00', is_bonus: false }]);
      const audit = await tdb.owner.query("select data from audit_log where action = 'exam.questions_set' and entity_id = $1", [examId]);
      expect(audit.rows).toHaveLength(1);
      expect(audit.rows[0].data).toMatchObject({ bankQuestionIds: [m1, m2, e1], questionsHash: row?.data?.questionsHash });
      expect(JSON.stringify(audit.rows[0].data)).not.toContain('AUDIT-STEM');
      // Replacing the set removes the old rows.
      expect(await one(a.accessToken, 'exam.set_questions', { examId, questions: [{ bankQuestionId: m2 }] })).toMatchObject({ status: 'applied' });
      expect((await tdb.owner.query('select count(*)::int as n from exam_questions where exam_id = $1', [examId])).rows).toEqual([{ n: 1 }]);
      expect((await examRow(a.accessToken, examId))?.data).toMatchObject({ questionCount: 1, essayCount: 0, essaysHash: null, marksPool: '2.50' });
      // An empty set clears the hashes.
      expect(await one(a.accessToken, 'exam.set_questions', { examId, questions: [] })).toMatchObject({ status: 'applied' });
      expect((await examRow(a.accessToken, examId))?.data).toMatchObject({ questionCount: 0, questionsHash: null, marksPool: '0.00' });
    });

    it('unknown, cross-tenant or deleted bank questions -> not_found; duplicates and > 300 -> validation_failed', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const b = await signupTeacher(app, 'b@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const [qa, qdel] = await seedQuestions(app, a.accessToken, [{}, {}]);
      const [qb] = await seedQuestions(app, b.accessToken, [{}]);
      await one(a.accessToken, 'entity.delete', { entity: 'question', id: qdel });
      const examId = await seedExam(app, a.accessToken, { groupId: g });
      const set = (ids: string[]) => one(a.accessToken, 'exam.set_questions', { examId, questions: ids.map((bankQuestionId) => ({ bankQuestionId })) });
      expect(await set([qa, qb])).toMatchObject({ code: 'not_found' });
      expect(await set([qa, qdel])).toMatchObject({ code: 'not_found' });
      expect(await set([qa, randomUUID()])).toMatchObject({ code: 'not_found' });
      expect(await set([qa, qa])).toMatchObject({ code: 'validation_failed' });
      expect(await set(Array.from({ length: 301 }, () => randomUUID()))).toMatchObject({ code: 'validation_failed' });
      expect(await one(a.accessToken, 'exam.set_questions', { examId: randomUUID(), questions: [] })).toMatchObject({ code: 'not_found' });
      expect(await one(a.accessToken, 'exam.set_questions', { examId, questions: [{ bankQuestionId: qa, marks: '0' }] })).toMatchObject({ code: 'validation_failed' });
    });
  });

  describe('lifecycle', () => {
    it('allowed transitions; same status is a no-op; others are invalid_transition', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const examId = await seedExam(app, a.accessToken, { groupId: g });
      const to = (status: string) => one(a.accessToken, 'exam.set_status', { examId, status });
      expect(await to('running')).toMatchObject({ status: 'rejected', code: 'invalid_transition' });
      expect(await to('finished')).toMatchObject({ code: 'invalid_transition' });
      const head = (await feedAll(app, a.accessToken)).next;
      expect(await to('draft')).toMatchObject({ status: 'applied' });
      expect((await feedAll(app, a.accessToken)).next).toBe(head);
      for (const s of ['ready', 'draft', 'ready', 'running', 'paused', 'running', 'finished', 'running', 'paused', 'finished']) {
        expect(await to(s)).toMatchObject({ status: 'applied' });
      }
      expect(await to('ready')).toMatchObject({ code: 'invalid_transition' });
      expect(await to('deleted')).toMatchObject({ code: 'validation_failed' });
      const audits = await tdb.owner.query("select data from audit_log where action = 'exam.status_changed' and entity_id = $1 order by at", [examId]);
      expect(audits.rows).toHaveLength(10);
      expect(audits.rows[0].data).toEqual({ from: 'draft', to: 'ready' });
      // online: ready -> finished is not allowed; paper: it is.
      const online = await seedExam(app, a.accessToken, { groupId: g });
      await one(a.accessToken, 'exam.set_status', { examId: online, status: 'ready' });
      expect(await one(a.accessToken, 'exam.set_status', { examId: online, status: 'finished' })).toMatchObject({ code: 'invalid_transition' });
      const paper = await seedExam(app, a.accessToken, { groupId: g, kind: 'paper' });
      await one(a.accessToken, 'exam.set_status', { examId: paper, status: 'ready' });
      expect(await one(a.accessToken, 'exam.set_status', { examId: paper, status: 'finished' })).toMatchObject({ status: 'applied' });
      expect(await one(a.accessToken, 'exam.set_status', { examId: randomUUID(), status: 'ready' })).toMatchObject({ code: 'not_found' });
    });

    it('once running: set_questions and selection fields are exam_locked; participants still change', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const qs = await seedQuestions(app, a.accessToken, [{}, {}]);
      const examId = await seedExam(app, a.accessToken, { groupId: g, questions: qs, settings: { questionsPerStudent: 1 } });
      await one(a.accessToken, 'exam.set_status', { examId, status: 'ready' });
      // ready still allows set_questions and selection changes
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { shuffleOptions: true } })).toMatchObject({ status: 'applied' });
      await one(a.accessToken, 'exam.set_status', { examId, status: 'running' });
      expect(await one(a.accessToken, 'exam.set_questions', { examId, questions: [{ bankQuestionId: qs[0] }] })).toMatchObject({ code: 'exam_locked' });
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { questionsPerStudent: 2 } })).toMatchObject({ code: 'exam_locked' });
      for (const f of [{ kind: 'paper' }, { essaysPerStudent: 1 }, { shuffleQuestions: true }, { shuffleOptions: false }]) {
        expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: f })).toMatchObject({ code: 'exam_locked' });
      }
      const s = await student(a.accessToken);
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { smartStudents: [{ studentId: s, hardCount: 1 }] } })).toMatchObject({ code: 'exam_locked' });
      // Unchanged values of locked fields are not a change.
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { questionsPerStudent: 1, bonusStudentIds: [], title: 'Renamed' } })).toMatchObject({ status: 'applied' });
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { participantStudentIds: [s], durationMinutes: 60, examDate: '2026-12-11' } })).toMatchObject({ status: 'applied' });
      const row = await examRow(a.accessToken, examId);
      expect(row?.data).toMatchObject({ participantStudentIds: [s], title: 'Renamed', durationMinutes: 60, examDate: '2026-12-11', questionsPerStudent: 1 });
      const audits = await tdb.owner.query("select data from audit_log where action = 'exam.patched' and entity_id = $1 order by at", [examId]);
      expect(audits.rows[audits.rows.length - 1].data.before.durationMinutes).toBe(30);
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { participantStudentIds: [randomUUID()] } })).toMatchObject({ code: 'not_found' });
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: {} })).toMatchObject({ code: 'validation_failed' });
      expect(await one(a.accessToken, 'exam.patch', { id: randomUUID(), fields: { title: 'x' } })).toMatchObject({ code: 'not_found' });
    });

    it('entity.delete exam: status deleted, idempotent, audited; patch after delete -> entity_deleted', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const examId = await seedExam(app, a.accessToken, { groupId: g });
      expect(await one(a.accessToken, 'entity.delete', { entity: 'exam', id: examId })).toMatchObject({ status: 'applied', entityId: examId });
      expect(await one(a.accessToken, 'entity.delete', { entity: 'exam', id: examId })).toMatchObject({ status: 'applied' });
      expect(await one(a.accessToken, 'entity.delete', { entity: 'exam', id: randomUUID() })).toMatchObject({ code: 'not_found' });
      expect((await examRow(a.accessToken, examId))?.data).toMatchObject({ status: 'deleted' });
      expect((await tdb.owner.query("select count(*)::int as n from audit_log where action = 'exam.deleted'")).rows).toEqual([{ n: 1 }]);
      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { title: 'x' } })).toMatchObject({ code: 'entity_deleted' });
      // M2: like patch and regrade.
      expect(await one(a.accessToken, 'exam.set_status', { examId, status: 'draft' })).toMatchObject({ code: 'entity_deleted' });
      expect(await one(a.accessToken, 'exam.set_status', { examId, status: 'ready' })).toMatchObject({ code: 'entity_deleted' });
      expect(await one(a.accessToken, 'exam.set_questions', { examId, questions: [] })).toMatchObject({ code: 'entity_deleted' });
    });

    it('I3: set_questions and a selection patch re-derive existing results; set_questions resets an earlier regrade fix', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const g = await seedGroup(app, a.accessToken);
      const sid = await student(a.accessToken);
      const [q1, q2] = await seedQuestions(app, a.accessToken, [{}, {}]);
      const examId = await seedExam(app, a.accessToken, { groupId: g, questions: [q1, q2], status: 'ready' });
      const [e1, e2] = [q1, q2].map((b) => examQuestionId(examId, b));
      const id = examResultId(examId, sid);
      const result = async () => (await feedAll(app, a.accessToken)).changes.find((c) => c.entity === 'exam_results' && c.id === id)?.data;
      const answers = [{ questionId: e1, selectedOption: 1 }, { questionId: e2, selectedOption: 1 }];
      expect(await one(a.accessToken, 'exam_result.submit', { examId, studentId: sid, attempt: 0, revision: 1, status: 'submitted', answers, startedAt: '2026-12-10T09:00:00.000Z' })).toMatchObject({ data: { score: '2.00', totalMarks: '2.00' } });

      expect(await one(a.accessToken, 'exam.set_questions', { examId, questions: [{ bankQuestionId: q1, marks: '3' }] })).toMatchObject({ status: 'applied' });
      expect(await result()).toMatchObject({ score: '3.00', totalMarks: '3.00', unknownAnswerIds: [e2] });

      expect(await one(a.accessToken, 'exam.regrade', { examId, questionId: e1, action: 'set_key', correctOptions: [0] })).toMatchObject({ status: 'applied' });
      expect(await result()).toMatchObject({ score: '0.00' });
      // Re-snapshotting copies the bank key again: the regrade fix is gone and the result follows.
      expect(await one(a.accessToken, 'exam.set_questions', { examId, questions: [{ bankQuestionId: q1, marks: '3' }, { bankQuestionId: q2 }] })).toMatchObject({ status: 'applied' });
      expect(await result()).toMatchObject({ score: '4.00', totalMarks: '4.00', unknownAnswerIds: [] });

      expect(await one(a.accessToken, 'exam.patch', { id: examId, fields: { questionsPerStudent: 1 } })).toMatchObject({ status: 'applied' });
      const one1 = await result();
      expect(['1.00', '3.00']).toContain(one1?.totalMarks);
      expect(one1?.unknownAnswerIds).toHaveLength(1);
    });
  });

  it('permissions: create_exams for authoring, run_exams for status; exams feed needs view_exams', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const g = await seedGroup(app, a.accessToken);
    const examId = await seedExam(app, a.accessToken, { groupId: g });
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
    const runner = await staffSession(app, a.accessToken, { email: 'run@mail.com', role: 'assistant', permissions: ['run_exams'] });
    const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier' });
    expect(await one(assistant, 'exam.create', base(g))).toMatchObject({ code: 'forbidden' });
    expect(await one(assistant, 'exam.patch', { id: examId, fields: { title: 'x' } })).toMatchObject({ code: 'forbidden' });
    expect(await one(assistant, 'exam.set_questions', { examId, questions: [] })).toMatchObject({ code: 'forbidden' });
    expect(await one(assistant, 'exam.set_status', { examId, status: 'ready' })).toMatchObject({ code: 'forbidden' });
    expect(await one(assistant, 'entity.delete', { entity: 'exam', id: examId })).toMatchObject({ code: 'forbidden' });
    expect(await one(runner, 'exam.set_status', { examId, status: 'ready' })).toMatchObject({ status: 'applied' });
    expect((await feedAll(app, assistant)).changes.filter((c) => c.entity === 'exams')).toHaveLength(1);
    expect((await feedAll(app, cashier)).changes.filter((c) => c.entity === 'exams')).toEqual([]);
  });
});
