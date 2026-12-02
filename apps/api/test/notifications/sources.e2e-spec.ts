import { randomUUID } from 'node:crypto';
import { Injectable, INestApplication, OnModuleInit } from '@nestjs/common';
import Redis from 'ioredis';
import { sql } from 'kysely';
import request from 'supertest';
import { CLOCK } from '../../src/common/clock';
import { loadEnv } from '../../src/config/env';
import { examQuestionId, examResultId } from '../../src/exams/exam-ids';
import { invoiceId } from '../../src/money/money-ids';
import { NotificationService } from '../../src/notifications/notification.service';
import { PUSH_SENDER } from '../../src/notifications/push/push-sender';
import { PushWorker } from '../../src/notifications/push-worker';
import { signFormToken } from '../../src/registrations/form-token';
import { sessionRowId } from '../../src/sessions/session-ids';
import { CommandRegistry } from '../../src/sync/commands/command.registry';
import { CommandRejection } from '../../src/sync/commands/command.types';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, mcqSpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { FakePushSender } from '../support/fakes';
import { familyToken } from '../support/family';
import { currentCairoMonth, seedBillableStudent } from '../support/money';
import { cmd, type CommandInput, postCommands, signupTeacher } from '../support/sync';

/**
 * Test-only after-apply hooks, registered from the root test module (its onModuleInit runs after the
 * imported modules', so after NotificationHooks): Review Focus 1 rollback of a notification.
 */
@Injectable()
class FailingHook implements OnModuleInit {
  static mode: Record<string, 'reject' | 'error' | undefined> = {};
  constructor(private readonly commands: CommandRegistry) {}
  onModuleInit(): void {
    for (const type of ['payment.record', 'exam.set_status']) {
      this.commands.afterApply(type, async () => {
        const m = FailingHook.mode[type];
        if (m === 'reject') throw new CommandRejection('x', 'test hook rejection');
        if (m === 'error') throw new Error('test hook failure');
      });
    }
  }
}

const CARD = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD[Math.floor(Math.random() * CARD.length)]).join('');

/** Tenant-local (Africa/Cairo, the signup default) date `offset` days from today. */
function cairoDay(offset = 0): string {
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
  const d = new Date(`${today}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + offset);
  return d.toISOString().slice(0, 10);
}

/** Phase 2d Task 6: notification sources (after-apply hooks, registration alert, exam results). */
describe('notification sources', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let svc: NotificationService;
  let sender: FakePushSender;
  const secret = loadEnv().FORM_TOKEN_SECRET;
  /** CLOCK: real time unless a test pins it. */
  let fixedNow: number | null = null;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { trustProxy: 1, providers: [FailingHook], env: { TURNSTILE_ENABLED: false }, overrides: [{ token: CLOCK, value: () => fixedNow ?? Date.now() }] }));
    redis = new Redis(loadEnv().REDIS_URL);
    svc = app.get(NotificationService);
    sender = app.get(PUSH_SENDER);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    FailingHook.mode = {};
    fixedNow = null;
    sender.reset();
    jest.restoreAllMocks();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const one = async (token: string, c: CommandInput) => (await postCommands(app, token, [c])).body.results[0];
  const applied = async (token: string, type: string, payload: object) => {
    const r = await one(token, cmd(type, payload));
    expect(r).toMatchObject({ status: 'applied' });
    return r;
  };

  type NotificationRow = { id: string; kind: string; audience: string | null; title: string; body: string; data: Record<string, string>; contains_money: boolean; dedupe_key: string; recipient: string };
  const notifications = async (kind?: string): Promise<NotificationRow[]> =>
    (
      await tdb.owner.query(
        `select id, kind, audience, title, body, data, contains_money, dedupe_key, recipient from notifications ${kind ? 'where kind = $1' : ''} order by created_at, dedupe_key`,
        kind ? [kind] : [],
      )
    ).rows;
  const deliveries = async (): Promise<{ notification_id: string; device_id: string }[]> =>
    (await tdb.owner.query('select notification_id, device_id from notification_deliveries order by device_id')).rows;

  /** Redeems a `scope` code for the student and gives that device a push token; returns the device id. */
  async function device(token: string, studentId: string, scope: 'parent' | 'student', pushToken: string): Promise<string> {
    await familyToken(app, token, studentId, scope);
    const { rows } = await tdb.owner.query(
      `update family_devices d set push_token = $1 from access_codes c
        where c.id = d.access_code_id and c.tenant_id = d.tenant_id and c.student_id = $2 and c.scope = $3 and d.push_token is null
        returning d.id`,
      [pushToken, studentId, scope],
    );
    return rows[0].id;
  }
  async function staffDevice(tenantId: string, userId: string, pushToken: string): Promise<string> {
    const id = randomUUID();
    await tdb.owner.query('insert into staff_devices(id, tenant_id, user_id, push_token) values ($1, $2, $3, $4)', [id, tenantId, userId, pushToken]);
    return id;
  }

  const month = currentCairoMonth();
  const pay = (studentId: string, amount: string, opts: { clientTs?: string; commandId?: string } = {}) =>
    cmd('payment.record', { studentId, month, amount }, opts);

  describe('payment.record', () => {
    async function world(price = '250.00') {
      const a = await signupTeacher(app, 'a@mail.com');
      const s = await seedBillableStudent(app, a.accessToken, { price });
      const parentDev = await device(a.accessToken, s.studentId, 'parent', 'tok-parent');
      const studentDev = await device(a.accessToken, s.studentId, 'student', 'tok-student');
      return { a, ...s, parentDev, studentDev };
    }

    it('Review Focus 3: parent + student devices → one parent-only payment_recorded, one delivery (parent device), 250.00 ج.م, contains_money', async () => {
      const w = await world();
      const c = pay(w.studentId, '250.00');
      expect(await one(w.a.accessToken, c)).toMatchObject({ status: 'applied', data: { remaining: '0.00' } });
      const ns = await notifications();
      expect(ns).toHaveLength(1);
      expect(ns[0]).toMatchObject({
        kind: 'payment_recorded',
        recipient: 'family',
        audience: 'parent',
        contains_money: true,
        dedupe_key: `payment|${c.commandId}`,
        data: { studentId: w.studentId, month, invoiceId: invoiceId(w.studentId, month) },
      });
      expect(ns[0].body).toContain('250.00 ج.م');
      expect(ns[0].body).toContain('تم السداد بالكامل');
      expect(Object.keys(ns[0].data).sort()).toEqual(['invoiceId', 'month', 'studentId']);
      expect(await deliveries()).toEqual([{ notification_id: ns[0].id, device_id: w.parentDev }]);
    });

    it('formats amounts: "250.5" on a 300.00 invoice renders 250.50 ج.م and the remaining 49.50 ج.م', async () => {
      const w = await world('300.00');
      expect(await one(w.a.accessToken, pay(w.studentId, '250.5'))).toMatchObject({ status: 'applied' });
      const [n] = await notifications('payment_recorded');
      expect(n.body).toContain('250.50 ج.م');
      expect(n.body).toContain('المتبقي 49.50 ج.م');
    });

    it('a payment stored but not counted (older than the latest reopen) → no notification', async () => {
      const w = await world('300.00');
      const day1 = new Date(Date.now() - 2 * 86_400_000).toISOString().slice(0, 10);
      const at = (hhmm: string) => `${day1}T${hhmm}:00.000Z`;
      const P0 = pay(w.studentId, '100.00', { clientTs: at('09:00') });
      const R = cmd('payment.reopen', { studentId: w.studentId, month, seenCollected: '100.00', seenEventIds: [P0.commandId] }, { clientTs: at('10:00') });
      const P2 = pay(w.studentId, '50.00', { clientTs: at('09:30') });
      expect(await one(w.a.accessToken, P0)).toMatchObject({ status: 'applied' });
      expect(await one(w.a.accessToken, R)).toMatchObject({ status: 'applied' });
      expect(await one(w.a.accessToken, P2)).toMatchObject({ status: 'applied' });
      expect((await notifications('payment_recorded')).map((n) => n.dedupe_key)).toEqual([`payment|${P0.commandId}`]);
    });

    it('M8: a payment on a cancelled invoice → no notification (never "paid in full"); the payment is still taken', async () => {
      const w = await world();
      await applied(w.a.accessToken, 'invoice.create', { studentId: w.studentId, month });
      await applied(w.a.accessToken, 'invoice.cancel', { studentId: w.studentId, month });
      expect(await one(w.a.accessToken, pay(w.studentId, '100.00'))).toMatchObject({ status: 'applied' });
      expect((await tdb.owner.query('select count(*)::int n from payment_events')).rows[0].n).toBe(1);
      expect(await notifications()).toEqual([]);
      expect(await deliveries()).toEqual([]);
    });

    it('a soft-deleted student → no notification (the payment is still taken)', async () => {
      const w = await world();
      await applied(w.a.accessToken, 'entity.delete', { entity: 'student', id: w.studentId });
      expect(await one(w.a.accessToken, pay(w.studentId, '100.00'))).toMatchObject({ status: 'applied' });
      expect(await notifications()).toEqual([]);
    });

    it('Review Focus 1: a later hook rejecting → rejected x, 0 notifications/deliveries, the worker sends nothing', async () => {
      const w = await world();
      FailingHook.mode['payment.record'] = 'reject';
      expect(await one(w.a.accessToken, pay(w.studentId, '250.00'))).toMatchObject({ status: 'rejected', code: 'x' });
      expect(await notifications()).toEqual([]);
      expect(await deliveries()).toEqual([]);
      expect(await app.get(PushWorker).runOnce(new Date())).toMatchObject({ claimed: 0 });
      expect(sender.sent).toEqual([]);
    });

    it('Review Focus 1: a later hook throwing Error → retry, nothing written', async () => {
      const w = await world();
      FailingHook.mode['payment.record'] = 'error';
      expect(await one(w.a.accessToken, pay(w.studentId, '250.00'))).toMatchObject({ status: 'retry' });
      expect(await notifications()).toEqual([]);
      expect(await deliveries()).toEqual([]);
      expect((await tdb.owner.query('select 1 from payment_events')).rowCount).toBe(0);
    });

    it('Review Focus 1: replaying the applied batch → still one notification and one delivery per device; the worker sends once', async () => {
      const w = await world();
      const batch = [pay(w.studentId, '100.00')];
      expect((await postCommands(app, w.a.accessToken, batch)).body.results[0]).toMatchObject({ status: 'applied' });
      expect((await postCommands(app, w.a.accessToken, batch)).body.results[0]).toMatchObject({ status: 'applied', replayed: true });
      expect(await notifications()).toHaveLength(1);
      expect(await deliveries()).toHaveLength(1);
      expect(await app.get(PushWorker).runOnce(new Date())).toMatchObject({ claimed: 1, sent: 1 });
      expect(sender.sent.map((m) => m.token)).toEqual(['tok-parent']);
    });
  });

  describe('attendance.mark / homework.mark', () => {
    async function world() {
      const a = await signupTeacher(app, 'a@mail.com');
      const s = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
      const parentDev = await device(a.accessToken, s.studentId, 'parent', 'tok-parent');
      const studentDev = await device(a.accessToken, s.studentId, 'student', 'tok-student');
      return { a, ...s, parentDev, studentDev };
    }
    const mark = (kind: 'attendance' | 'homework', w: { studentId: string; groupId: string }, status: string, date = cairoDay()) =>
      cmd(`${kind}.mark`, { studentId: w.studentId, groupId: w.groupId, date, status });

    it('absent → one attendance_absent (both devices); the same status again → still one; present → one attendance_present', async () => {
      const w = await world();
      const date = cairoDay();
      const rowId = sessionRowId('attendance', w.studentId, w.groupId, date);
      expect(await one(w.a.accessToken, mark('attendance', w, 'absent', date))).toMatchObject({ status: 'applied' });
      const absent = await notifications('attendance_absent');
      expect(absent).toHaveLength(1);
      expect(absent[0]).toMatchObject({ audience: 'both', contains_money: false, dedupe_key: `attendance|${rowId}|absent` });
      expect(absent[0].body).toContain('غياب');
      expect((await deliveries()).map((d) => d.device_id).sort()).toEqual([w.parentDev, w.studentDev].sort());

      expect(await one(w.a.accessToken, mark('attendance', w, 'absent', date))).toMatchObject({ status: 'applied' });
      expect(await notifications('attendance_absent')).toHaveLength(1);

      expect(await one(w.a.accessToken, mark('attendance', w, 'present', date))).toMatchObject({ status: 'applied' });
      const present = await notifications('attendance_present');
      expect(present).toHaveLength(1);
      expect(present[0].dedupe_key).toBe(`attendance|${rowId}|present`);
      expect(await notifications()).toHaveLength(2);
    });

    it('a date 3 days back → none (2 days back still notifies, tenant-local today); a soft-deleted student → none', async () => {
      const w = await world();
      // 2026-11-20T22:30Z is 00:30 on 2026-11-21 in Cairo (UTC+2): tenant-local today is the 21st, not the UTC 20th.
      fixedNow = Date.parse('2026-11-20T22:30:00Z');
      expect(await one(w.a.accessToken, mark('attendance', w, 'absent', '2026-11-18'))).toMatchObject({ status: 'applied' });
      expect(await notifications()).toEqual([]);
      expect(await one(w.a.accessToken, mark('attendance', w, 'absent', '2026-11-19'))).toMatchObject({ status: 'applied' });
      expect(await notifications()).toHaveLength(1);
      fixedNow = null;

      await applied(w.a.accessToken, 'entity.delete', { entity: 'student', id: w.studentId });
      expect(await one(w.a.accessToken, mark('attendance', w, 'present'))).toMatchObject({ status: 'applied' });
      expect(await one(w.a.accessToken, mark('homework', w, 'done'))).toMatchObject({ status: 'applied' });
      expect(await notifications()).toHaveLength(1);
    });

    it('homework.mark done → homework notification "… تم التسليم"', async () => {
      const w = await world();
      const date = cairoDay();
      expect(await one(w.a.accessToken, mark('homework', w, 'done', date))).toMatchObject({ status: 'applied' });
      const [n] = await notifications('homework');
      expect(n).toMatchObject({ audience: 'both', dedupe_key: `homework|${sessionRowId('homework', w.studentId, w.groupId, date)}|done` });
      expect(n.body.endsWith('تم التسليم')).toBe(true);
    });

    it('a notification that aborts the transaction (SQL error inside enqueue) → the command still applies and its row persists', async () => {
      const w = await world();
      jest.spyOn(svc, 'enqueue').mockImplementationOnce(async (trx) => {
        await sql`select 1/0`.execute(trx);
        return null;
      });
      expect(await one(w.a.accessToken, mark('attendance', w, 'absent'))).toMatchObject({ status: 'applied' });
      expect((await tdb.owner.query('select status from attendance')).rows).toEqual([{ status: 'absent' }]);
      expect(await notifications()).toEqual([]);
    });

    it('a failing notification (enqueue throws) → the command still applies, the row exists, no notification', async () => {
      const w = await world();
      jest.spyOn(svc, 'enqueue').mockRejectedValueOnce(new Error('notification bug'));
      expect(await one(w.a.accessToken, mark('attendance', w, 'absent'))).toMatchObject({ status: 'applied' });
      expect((await tdb.owner.query('select status from attendance')).rows).toEqual([{ status: 'absent' }]);
      expect(await notifications()).toEqual([]);
      expect(await deliveries()).toEqual([]);
    });
  });

  describe('pending registration', () => {
    let ipN = 0;
    const submit = (slug: string, b: object) =>
      request(app.getHttpServer())
        .post(`/public/t/${slug}/registrations`)
        .set('X-Forwarded-For', `10.77.${Math.floor(++ipN / 250)}.${ipN % 250}`)
        .send(b);
    const body = (tenantId: string, extra: Record<string, unknown> = {}) => ({
      name: 'Student Number One',
      gradeYear: '1st_secondary',
      parentPhone: '01012345678',
      areaName: 'Nasr City',
      formToken: signFormToken(secret, tenantId, Date.now() - 5_000),
      ...extra,
    });
    async function teacher() {
      const a = await signupTeacher(app, 'a@mail.com');
      await tdb.owner.query("update tenants set slug = 'mr-a' where id = $1", [a.tenantId]);
      const ownerDev = await staffDevice(a.tenantId, a.userId, 'tok-owner');
      return { ...a, ownerDev };
    }

    it('submit → one staff alert delivered to the owner device; a duplicate submit → no second alert', async () => {
      const a = await teacher();
      expect((await submit('mr-a', body(a.tenantId))).status).toBe(202);
      const regId = (await tdb.owner.query('select id from pending_registrations')).rows[0].id;
      const ns = await notifications();
      expect(ns).toHaveLength(1);
      expect(ns[0]).toMatchObject({
        kind: 'pending_registration',
        recipient: 'staff',
        audience: null,
        dedupe_key: `pending_registration|${regId}`,
        data: { registrationId: regId },
        title: 'طلب تسجيل جديد',
      });
      expect(await deliveries()).toEqual([{ notification_id: ns[0].id, device_id: a.ownerDev }]);

      expect((await submit('mr-a', body(a.tenantId))).status).toBe(202);
      expect(await notifications()).toHaveLength(1);
    });

    it('Review Focus 1: a registration failing its CHECK (400 validation_failed) → no staff alert', async () => {
      const a = await teacher();
      await tdb.owner.query("alter table pending_registrations add constraint test_no_forbidden check (area_name <> 'Forbidden')");
      try {
        const r = await submit('mr-a', body(a.tenantId, { areaName: 'Forbidden' }));
        expect([r.status, r.body.error?.code]).toEqual([400, 'validation_failed']);
      } finally {
        await tdb.owner.query('alter table pending_registrations drop constraint test_no_forbidden');
      }
      expect(await notifications()).toEqual([]);
      expect(await deliveries()).toEqual([]);
    });
  });

  describe('exam results', () => {
    const submitPayload = (examId: string, studentId: string, answers: object[], status = 'submitted') => ({
      examId, studentId, attempt: 0, revision: 1, status, answers, startedAt: '2026-12-10T09:00:00.000Z',
      ...(status === 'submitted' ? { submittedAt: '2026-12-10T09:30:00.000Z' } : {}),
    });
    async function world() {
      const a = await signupTeacher(app, 'a@mail.com');
      const groupId = await seedGroup(app, a.accessToken);
      const sid = randomUUID();
      await applied(a.accessToken, 'student.create', { id: sid, cardCode: cardCode(), name: 'Ali', groupId });
      const parentDev = await device(a.accessToken, sid, 'parent', 'tok-parent');
      const studentDev = await device(a.accessToken, sid, 'student', 'tok-student');
      return { a, groupId, sid, parentDev, studentDev };
    }
    /** Two one-mark MCQs (key 1); sid answers q0 right and q1 wrong (option 0) → 1.00 of 2.00. */
    async function mcqExam(w: Awaited<ReturnType<typeof world>>, status: 'running' | 'finished' = 'running') {
      const bank = await seedQuestions(app, w.a.accessToken, [mcqSpec(), mcqSpec()]);
      const examId = await seedExam(app, w.a.accessToken, { groupId: w.groupId, questions: bank, status, title: 'Algebra' });
      const q = bank.map((b) => examQuestionId(examId, b));
      return { examId, q };
    }
    const setStatus = (examId: string, status: string) => cmd('exam.set_status', { examId, status });

    it('R11: submit while running → none; set_status finished → one shown (parent + student deliveries); replay → still one; finished → running → finished → still one', async () => {
      const w = await world();
      const e = await mcqExam(w);
      await applied(w.a.accessToken, 'exam_result.submit', submitPayload(e.examId, w.sid, [{ questionId: e.q[0], selectedOption: 1 }, { questionId: e.q[1], selectedOption: 0 }]));
      expect(await notifications()).toEqual([]);

      const finish = [setStatus(e.examId, 'finished')];
      expect((await postCommands(app, w.a.accessToken, finish)).body.results[0]).toMatchObject({ status: 'applied' });
      const resultId = examResultId(e.examId, w.sid);
      const ns = await notifications('exam_result');
      expect(ns).toHaveLength(1);
      expect(ns[0]).toMatchObject({
        audience: 'both',
        contains_money: false,
        title: 'نتيجة امتحان',
        dedupe_key: `exam_result|${resultId}|1`,
        data: { studentId: w.sid, examId: e.examId, resultId, score: '1.00', total: '2.00' },
      });
      expect(ns[0].body).toBe('Ali — Algebra: 1.00 من 2.00');
      expect((await deliveries()).map((d) => d.device_id).sort()).toEqual([w.parentDev, w.studentDev].sort());

      expect((await postCommands(app, w.a.accessToken, finish)).body.results[0]).toMatchObject({ status: 'applied', replayed: true });
      expect(await notifications()).toHaveLength(1);

      await applied(w.a.accessToken, 'exam.set_status', { examId: e.examId, status: 'running' });
      await applied(w.a.accessToken, 'exam.set_status', { examId: e.examId, status: 'finished' });
      expect(await notifications()).toHaveLength(1);
    });

    it('C13: regrade changing a visible grade → grade_changed n=2; identical regrade → none; back to the first grade → n=3', async () => {
      const w = await world();
      const e = await mcqExam(w, 'finished');
      await applied(w.a.accessToken, 'exam_result.submit', submitPayload(e.examId, w.sid, [{ questionId: e.q[0], selectedOption: 1 }, { questionId: e.q[1], selectedOption: 0 }]));
      const resultId = examResultId(e.examId, w.sid);
      expect((await notifications()).map((n) => n.dedupe_key)).toEqual([`exam_result|${resultId}|1`]);

      const regrade = (opts: number[]) => ({ examId: e.examId, questionId: e.q[1], action: 'set_key', correctOptions: opts });
      await applied(w.a.accessToken, 'exam.regrade', regrade([0]));
      let ns = await notifications();
      expect(ns).toHaveLength(2);
      expect(ns[1]).toMatchObject({ title: 'تعديل نتيجة امتحان', dedupe_key: `exam_result|${resultId}|2`, data: { score: '2.00', total: '2.00' } });

      await applied(w.a.accessToken, 'exam.regrade', regrade([0]));
      expect(await notifications()).toHaveLength(2);

      await applied(w.a.accessToken, 'exam.regrade', regrade([1]));
      ns = await notifications();
      expect(ns).toHaveLength(3);
      expect(ns[2]).toMatchObject({ title: 'تعديل نتيجة امتحان', dedupe_key: `exam_result|${resultId}|3`, data: { score: '1.00', total: '2.00' } });
    });

    it('essay: essay.grade while approval is pending → none; exam_result.approve on a finished exam → one shown', async () => {
      const w = await world();
      const bank = await seedQuestions(app, w.a.accessToken, [mcqSpec(), essaySpec({ defaultMarks: '2.00' })]);
      const examId = await seedExam(app, w.a.accessToken, { groupId: w.groupId, questions: bank, status: 'finished', title: 'Essay' });
      const q = bank.map((b) => examQuestionId(examId, b));
      await applied(w.a.accessToken, 'exam_result.submit', submitPayload(examId, w.sid, [{ questionId: q[0], selectedOption: 1 }, { questionId: q[1], textAnswer: 'because' }]));
      await applied(w.a.accessToken, 'essay.grade', { examId, studentId: w.sid, questionId: q[1], marks: '1.50' });
      expect(await notifications()).toEqual([]);
      await applied(w.a.accessToken, 'exam_result.approve', { examId, studentIds: [w.sid] });
      const ns = await notifications('exam_result');
      expect(ns).toHaveLength(1);
      expect(ns[0]).toMatchObject({ title: 'نتيجة امتحان', data: { score: '2.50', total: '3.00' } });
    });

    it('a blocked or in-progress result → none', async () => {
      const w = await world();
      const e = await mcqExam(w, 'finished');
      await applied(w.a.accessToken, 'exam_result.submit', submitPayload(e.examId, w.sid, [{ questionId: e.q[0], selectedOption: 1 }], 'in_progress'));
      await applied(w.a.accessToken, 'exam_result.submit', { ...submitPayload(e.examId, w.sid, [{ questionId: e.q[0], selectedOption: 1 }], 'blocked'), revision: 2, blockedReason: 'tab' });
      expect(await notifications()).toEqual([]);
      await applied(w.a.accessToken, 'exam.set_status', { examId: e.examId, status: 'running' });
      await applied(w.a.accessToken, 'exam.set_status', { examId: e.examId, status: 'finished' });
      expect(await notifications()).toEqual([]);
    });

    it('a failing listener → set_status still applied, family_visible set, no notification', async () => {
      const w = await world();
      const e = await mcqExam(w);
      await applied(w.a.accessToken, 'exam_result.submit', submitPayload(e.examId, w.sid, [{ questionId: e.q[0], selectedOption: 1 }]));
      jest.spyOn(svc, 'enqueue').mockRejectedValueOnce(new Error('notification bug'));
      await applied(w.a.accessToken, 'exam.set_status', { examId: e.examId, status: 'finished' });
      expect((await tdb.owner.query('select family_visible from exam_results')).rows).toEqual([{ family_visible: true }]);
      expect(await notifications()).toEqual([]);
    });

    it('an exam announcement that aborts the transaction → set_status still applied, family_visible set, no notification', async () => {
      const w = await world();
      const e = await mcqExam(w);
      await applied(w.a.accessToken, 'exam_result.submit', submitPayload(e.examId, w.sid, [{ questionId: e.q[0], selectedOption: 1 }]));
      jest.spyOn(svc, 'enqueue').mockImplementationOnce(async (trx) => {
        await sql`select 1/0`.execute(trx);
        return null;
      });
      await applied(w.a.accessToken, 'exam.set_status', { examId: e.examId, status: 'finished' });
      expect((await tdb.owner.query('select family_visible from exam_results')).rows).toEqual([{ family_visible: true }]);
      expect((await tdb.owner.query('select status from exams')).rows).toEqual([{ status: 'finished' }]);
      expect(await notifications()).toEqual([]);
    });

    it('a rejected exam command (a later hook rejects set_status) → no notification, nothing shown', async () => {
      const w = await world();
      const e = await mcqExam(w);
      await applied(w.a.accessToken, 'exam_result.submit', submitPayload(e.examId, w.sid, [{ questionId: e.q[0], selectedOption: 1 }]));
      FailingHook.mode['exam.set_status'] = 'reject';
      expect(await one(w.a.accessToken, setStatus(e.examId, 'finished'))).toMatchObject({ status: 'rejected', code: 'x' });
      expect((await tdb.owner.query('select family_visible from exam_results')).rows).toEqual([{ family_visible: false }]);
      expect(await notifications()).toEqual([]);
      expect(await deliveries()).toEqual([]);
    });
  });
});
