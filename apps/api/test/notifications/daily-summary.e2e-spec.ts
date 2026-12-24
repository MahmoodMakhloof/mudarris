import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { examQuestionId } from '../../src/exams/exam-ids';
import { ExamFamilyReads } from '../../src/exams/exam-family-reads.service';
import { DailySummaryJob } from '../../src/notifications/daily-summary.job';
import { EXAM_RESULTS_SOURCE, ExamFamilyResultsSource, type ExamResultsSource } from '../../src/notifications/exam-results.source';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { mcqSpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { familyToken } from '../support/family';
import { seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const CARD = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD[Math.floor(Math.random() * CARD.length)]).join('');

/** The injected test day (Monday 30 November 2026; Cairo is UTC+2 in winter). */
const DAY = '2026-11-30';
/** 21:00 Cairo on DAY: the default daily_summary_hour. */
const AT_21 = new Date('2026-11-30T19:00:00Z');

/** Phase 2d Task 8: the daily summary job (tenant-local day and hour, one per student per day). */
describe('daily summary job', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let job: DailySummaryJob;
  /** EXAM_RESULTS_SOURCE: the real adapter unless a test binds a fake. */
  let real: ExamResultsSource;
  let fakeResults: ExamResultsSource['forDay'] | null = null;
  const source: ExamResultsSource = { forDay: (trx, ids, date, tz) => (fakeResults ?? real.forDay.bind(real))(trx, ids, date, tz) };

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, {
      overrides: [
        // Commands and hooks run on the real clock; the job takes `now` as an argument.
        { token: CLOCK, value: () => Date.now() },
        { token: EXAM_RESULTS_SOURCE, value: source },
      ],
    }));
    redis = new Redis(loadEnv().REDIS_URL);
    real = new ExamFamilyResultsSource(app.get(ExamFamilyReads));
    job = app.get(DailySummaryJob);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    fakeResults = null;
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const applied = async (token: string, type: string, payload: object) => {
    const r = (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
    expect(r).toMatchObject({ status: 'applied' });
    return r;
  };

  type SummaryRow = { tenant_id: string; student_id: string; audience: string; title: string; body: string; data: Record<string, string>; contains_money: boolean; dedupe_key: string };
  const summaries = async (): Promise<SummaryRow[]> =>
    (
      await tdb.owner.query(
        `select tenant_id, student_id, audience, title, body, data, contains_money, dedupe_key
           from notifications where kind = 'daily_summary' order by dedupe_key`,
      )
    ).rows;
  const summaryDeliveries = async (): Promise<{ device_id: string; next_attempt_at: Date }[]> =>
    (
      await tdb.owner.query(
        `select d.device_id, d.next_attempt_at from notification_deliveries d
           join notifications n on n.id = d.notification_id where n.kind = 'daily_summary' order by d.device_id`,
      )
    ).rows;
  const profile = (tenantId: string, set: string) => tdb.owner.query(`update teacher_profiles set ${set} where tenant_id = $1`, [tenantId]);

  /** A billable (250.00 monthly) student with attendance `present` and homework `done` on `date` (unless `active: false`). */
  async function student(token: string, opts: { date?: string; active?: boolean } = {}) {
    const s = await seedBillableStudent(app, token, { price: '250.00' });
    if (opts.active !== false) {
      const key = { studentId: s.studentId, groupId: s.groupId, date: opts.date ?? DAY };
      await applied(token, 'attendance.mark', { ...key, status: 'present' });
      await applied(token, 'homework.mark', { ...key, status: 'done' });
    }
    return s;
  }
  /** Redeems a `scope` code for the student and gives that device a push token; returns the device id. */
  async function device(token: string, studentId: string, scope: 'parent' | 'student'): Promise<string> {
    await familyToken(app, token, studentId, scope);
    const { rows } = await tdb.owner.query(
      `update family_devices d set push_token = $1 from access_codes c
        where c.id = d.access_code_id and c.tenant_id = d.tenant_id and c.student_id = $2 and c.scope = $3 and d.push_token is null
        returning d.id`,
      [`tok-${scope}-${studentId}`, studentId, scope],
    );
    return rows[0].id;
  }

  describe('Review Focus 4: tenant-local hour, DST, once per day', () => {
    it('Cairo hour 21, winter (UTC+2): 18:59Z → none, 19:00Z → sent', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const s = await student(a.accessToken);
      expect(await job.runOnce(new Date('2026-11-30T18:59:00Z'))).toEqual({ tenants: 1, sent: 0, failed: [] });
      expect(await summaries()).toEqual([]);
      expect(await job.runOnce(AT_21)).toEqual({ tenants: 1, sent: 2, failed: [] });
      const rows = await summaries();
      expect(rows.map((r) => r.dedupe_key)).toEqual([`daily_summary|parent|${s.studentId}|${DAY}`, `daily_summary|student|${s.studentId}|${DAY}`]);
      expect(rows.map((r) => r.audience)).toEqual(['parent', 'student']);
      for (const r of rows) expect(r).toMatchObject({ tenant_id: a.tenantId, student_id: s.studentId, title: 'ملخص اليوم', data: { studentId: s.studentId, date: DAY } });
    });

    it('tells who had the class what was taught and the homework, and nobody else', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const s = await student(a.accessToken);
      const away = await student(a.accessToken, { active: false });
      await applied(a.accessToken, 'class.log', { groupId: s.groupId, date: DAY, topic: 'المعادلات', homework: 'صفحة 40' });
      await applied(a.accessToken, 'class.log', { groupId: away.groupId, date: DAY, topic: 'حاجة تانية' });
      expect((await job.runOnce(AT_21)).sent).toBe(2);
      const rows = await summaries();
      expect(rows.every((r) => r.student_id === s.studentId && r.body.includes('اتشرح: المعادلات') && r.body.includes('واجب المرة الجاية: صفحة 40'))).toBe(true);
    });

    it('Cairo hour 21, summer (UTC+3): 17:59Z → none, 18:00Z → sent', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      await student(a.accessToken, { date: '2026-07-15' });
      expect((await job.runOnce(new Date('2026-07-15T17:59:00Z'))).sent).toBe(0);
      expect((await job.runOnce(new Date('2026-07-15T18:00:00Z'))).sent).toBe(2);
      expect((await summaries()).every((r) => r.dedupe_key.endsWith('|2026-07-15'))).toBe(true);
    });

    it('Asia/Dubai at 17:00Z (21:00 local) → sent, while Cairo at the same instant (19:00 local) → not', async () => {
      const cairo = await signupTeacher(app, 'cairo@mail.com');
      const dubai = await signupTeacher(app, 'dubai@mail.com');
      await profile(dubai.tenantId, "timezone = 'Asia/Dubai'");
      await student(cairo.accessToken);
      const d = await student(dubai.accessToken);
      expect(await job.runOnce(new Date('2026-11-30T17:00:00Z'))).toEqual({ tenants: 2, sent: 2, failed: [] });
      const rows = await summaries();
      expect(rows).toHaveLength(2);
      expect(rows.every((r) => r.tenant_id === dubai.tenantId && r.student_id === d.studentId)).toBe(true);
    });

    it('two concurrent runs → one parent and one student row per student; a rerun at 21:30 → 0 new rows and 0 new deliveries', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const s1 = await student(a.accessToken);
      const s2 = await student(a.accessToken);
      await device(a.accessToken, s1.studentId, 'parent');
      await device(a.accessToken, s1.studentId, 'student');
      const [r1, r2] = await Promise.all([job.runOnce(AT_21), job.runOnce(AT_21)]);
      expect(r1.failed).toEqual([]);
      expect(r2.failed).toEqual([]);
      expect(r1.sent + r2.sent).toBe(4);
      const rows = await summaries();
      expect(rows.map((r) => `${r.student_id}|${r.audience}`).sort()).toEqual(
        [`${s1.studentId}|parent`, `${s1.studentId}|student`, `${s2.studentId}|parent`, `${s2.studentId}|student`].sort(),
      );
      expect(await summaryDeliveries()).toHaveLength(2);

      expect(await job.runOnce(new Date('2026-11-30T19:30:00Z'))).toEqual({ tenants: 1, sent: 0, failed: [] });
      expect(await summaries()).toHaveLength(4);
      expect(await summaryDeliveries()).toHaveLength(2);
    });

    it('00:00 local on Dec 1 (22:00Z) with nothing sent on Nov 30 → no Nov 30 summary (not sent late), no Dec 1 summary yet', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      await student(a.accessToken);
      await student(a.accessToken, { date: '2026-12-01' });
      expect(await job.runOnce(new Date('2026-11-30T22:00:00Z'))).toEqual({ tenants: 1, sent: 0, failed: [] });
      expect(await summaries()).toEqual([]);
    });

    it('quiet hours 22→7, summary hour 23 → the in-app row exists at 23:00 local; the delivery waits until 07:00 local (winter and summer)', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      await profile(a.tenantId, 'daily_summary_hour = 23, quiet_hours_start = 22, quiet_hours_end = 7');
      const winter = await student(a.accessToken);
      const summer = await student(a.accessToken, { date: '2026-07-15' });
      const winterDev = await device(a.accessToken, winter.studentId, 'parent');
      const summerDev = await device(a.accessToken, summer.studentId, 'parent');

      // 23:00 Cairo winter (UTC+2) → release 07:00 Cairo next day = 05:00Z.
      expect((await job.runOnce(new Date('2026-11-30T21:00:00Z'))).sent).toBe(2);
      // 23:00 Cairo summer (UTC+3) → release 07:00 Cairo next day = 04:00Z.
      expect((await job.runOnce(new Date('2026-07-15T20:00:00Z'))).sent).toBe(2);
      expect(await summaries()).toHaveLength(4);
      const byDevice = new Map((await summaryDeliveries()).map((d) => [d.device_id, d.next_attempt_at.toISOString()]));
      expect(byDevice.get(winterDev)).toBe('2026-12-01T05:00:00.000Z');
      expect(byDevice.get(summerDev)).toBe('2026-07-16T04:00:00.000Z');
    });
  });

  describe('content and selection', () => {
    it('present + done + a 250.00 invoice with 100.00 collected: the parent row has the dues line; the student row has no money', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const s = await student(a.accessToken);
      await applied(a.accessToken, 'payment.record', { studentId: s.studentId, month: '2026-11', amount: '100.00' });
      expect((await job.runOnce(AT_21)).sent).toBe(2);
      const [parent, studentRow] = await summaries();
      expect(parent.audience).toBe('parent');
      expect(parent.contains_money).toBe(true);
      expect(parent.body).toContain('الحضور: حاضر');
      expect(parent.body).toContain('الواجب: اتسلّم');
      expect(parent.body).toContain('المتبقي 150.00 ج.م');
      expect(studentRow.audience).toBe('student');
      expect(studentRow.contains_money).toBe(false);
      expect(studentRow.body).toContain('الحضور: حاضر');
      expect(studentRow.body).toContain('الواجب: اتسلّم');
      expect(studentRow.body).not.toContain('ج.م');
    });

    it('a student with no activity today → nothing, even with dues', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const s = await student(a.accessToken, { active: false });
      await applied(a.accessToken, 'payment.record', { studentId: s.studentId, month: '2026-11', amount: '100.00' });
      expect(await job.runOnce(AT_21)).toEqual({ tenants: 1, sent: 0, failed: [] });
      expect(await summaries()).toEqual([]);
    });

    it('daily_summary_enabled=false → nothing', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      await student(a.accessToken);
      await profile(a.tenantId, 'daily_summary_enabled = false');
      expect(await job.runOnce(AT_21)).toEqual({ tenants: 1, sent: 0, failed: [] });
      expect(await summaries()).toEqual([]);
    });

    it('a suspended tenant → still sent', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      await student(a.accessToken);
      await tdb.owner.query("update tenants set status = 'suspended' where id = $1", [a.tenantId]);
      expect((await job.runOnce(AT_21)).sent).toBe(2);
      expect(await summaries()).toHaveLength(2);
    });

    it("a failure at tenant B's 2nd student → B rolled back (0 rows), A complete, failed [B]; a rerun completes B", async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const b = await signupTeacher(app, 'b@mail.com');
      for (const t of [a, b]) {
        await student(t.accessToken);
        await student(t.accessToken);
      }
      const r = await job.runOnce(AT_21, {
        onStudent: (tenantId, n) => {
          if (tenantId === b.tenantId && n === 2) throw new Error('injected failure');
        },
      });
      expect(r).toEqual({ tenants: 2, sent: 4, failed: [b.tenantId] });
      const rows = await summaries();
      expect(rows).toHaveLength(4);
      expect(rows.every((row) => row.tenant_id === a.tenantId)).toBe(true);

      expect(await job.runOnce(AT_21)).toEqual({ tenants: 2, sent: 4, failed: [] });
      const after = await summaries();
      expect(after.filter((row) => row.tenant_id === b.tenantId)).toHaveLength(4);
      expect(after).toHaveLength(8);
    });

    it('a test-bound ExamResultsSource returning one result → a الامتحانات line in both rows (the student counts as active)', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const s = await student(a.accessToken, { active: false });
      const calls: { date: string; tz: string }[] = [];
      fakeResults = async (_trx, ids, date, tz) => {
        calls.push({ date, tz });
        return new Map(ids.filter((id) => id === s.studentId).map((id) => [id, [{ examTitle: 'Algebra', score: '18.50', total: '20.00' }]]));
      };
      expect((await job.runOnce(AT_21)).sent).toBe(2);
      expect(calls).toEqual([{ date: DAY, tz: 'Africa/Cairo' }]);
      const rows = await summaries();
      expect(rows).toHaveLength(2);
      for (const r of rows) {
        expect(r.body).toContain('الامتحانات: Algebra 18.50 من 20.00');
        expect(r.body).not.toContain('الحضور');
      }
    });
  });

  describe('exam lines through ExamFamilyReads.visibleOnDay (the real source)', () => {
    async function examWorld() {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const sid = randomUUID();
      await applied(a.accessToken, 'student.create', { id: sid, cardCode: cardCode(), name: 'Ali', groupId });
      const bank = await seedQuestions(app, a.accessToken, [mcqSpec(), mcqSpec()]);
      const examId = await seedExam(app, a.accessToken, { groupId, questions: bank, status: 'running', title: 'Algebra' });
      const q = bank.map((b) => examQuestionId(examId, b));
      // q0 right, q1 wrong → 1.00 of 2.00.
      await applied(a.accessToken, 'exam_result.submit', {
        examId, studentId: sid, attempt: 0, revision: 1, status: 'submitted',
        answers: [{ questionId: q[0], selectedOption: 1 }, { questionId: q[1], selectedOption: 0 }],
        startedAt: '2026-11-30T09:00:00.000Z', submittedAt: '2026-11-30T09:30:00.000Z',
      });
      return { a, groupId, sid, examId };
    }
    /** family_visible_at is stamped with DB now(), not CLOCK (C7): backdate it to the test day as the owner. */
    const backdate = () => tdb.owner.query("update exam_results set family_visible_at = '2026-11-30T15:00:00Z' where family_visible_at is not null");

    it('a result made visible (set_status finished), first-visible on the test day → a الامتحانات line; no attendance or homework needed', async () => {
      const w = await examWorld();
      await applied(w.a.accessToken, 'exam.set_status', { examId: w.examId, status: 'finished' });
      await backdate();
      expect((await job.runOnce(AT_21)).sent).toBe(2);
      const rows = await summaries();
      expect(rows).toHaveLength(2);
      for (const r of rows) {
        expect(r.student_id).toBe(w.sid);
        expect(r.body).toContain('الامتحانات: Algebra 1.00 من 2.00');
      }
    });

    it('a result still hidden (exam back to running; first-visible time kept on the test day) → no line', async () => {
      const w = await examWorld();
      await applied(w.a.accessToken, 'exam.set_status', { examId: w.examId, status: 'finished' });
      await applied(w.a.accessToken, 'exam.set_status', { examId: w.examId, status: 'running' });
      await backdate();
      expect((await tdb.owner.query('select family_visible, family_visible_at is not null as stamped from exam_results')).rows).toEqual([{ family_visible: false, stamped: true }]);
      // No other activity: the hidden result alone does not make the student active.
      expect((await job.runOnce(AT_21)).sent).toBe(0);
      // With attendance the summary is sent, without the exam line.
      await applied(w.a.accessToken, 'attendance.mark', { studentId: w.sid, groupId: w.groupId, date: DAY, status: 'present' });
      expect((await job.runOnce(AT_21)).sent).toBe(2);
      for (const r of await summaries()) {
        expect(r.body).toContain('الحضور: حاضر');
        expect(r.body).not.toContain('الامتحانات');
      }
    });
  });
});
