import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { ACTIVITY } from '../../src/activity/activity.service';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher, staffSession } from '../support/sync';

type Item = Record<string, unknown> & { id: string; action: string; at: string };

describe('GET /activity', () => {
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

  const month = currentCairoMonth();
  const get = (token: string, query = '') => request(app.getHttpServer()).get(`/activity${query}`).set({ Authorization: `Bearer ${token}` });
  const list = async (token: string, query = ''): Promise<Item[]> => {
    const r = await get(token, query);
    expect(r.status).toBe(200);
    return r.body.items;
  };
  const idOf = async (email: string) => (await tdb.owner.query('select id from staff_users where email = $1', [email])).rows[0].id;
  const run = async (token: string, ...commands: CommandInput[]) => {
    for (const c of commands) {
      const r = (await postCommands(app, token, [c])).body.results[0];
      expect(r).toMatchObject({ status: 'applied' });
    }
  };

  it('a payment that was undone, by name: who, to whom, how much and why; the payment itself is not news', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier', displayName: 'منى' });
    const pay = cmd('payment.record', { studentId, month, amount: '200.00', method: 'cash' });
    await run(cashier, pay);
    const before = await list(a.accessToken);
    expect(before.map((i) => i.action)).not.toContain('payment.recorded');

    await run(cashier, cmd('payment.reopen', { studentId, month, reason: 'المبلغ غلط', seenCollected: '200.00', seenEventIds: [pay.commandId] }));
    const [undone] = await list(a.accessToken, '?topic=money');
    const name = (await tdb.owner.query('select name from students where id = $1', [studentId])).rows[0].name;
    expect(undone).toEqual({
      id: expect.any(String),
      at: expect.stringMatching(/Z$/),
      action: 'payment.reopened',
      topic: 'money',
      actor: { id: await idOf('c@mail.com'), name: 'منى' },
      about: { kind: 'student', id: studentId, name },
      exam: null,
      month,
      amount: '200.00',
      from: null,
      to: null,
      note: 'المبلغ غلط',
      detail: null,
      terms: null,
    });
  });

  it('what a student or a group pays, before and after; a change of anything else is not it', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId, groupId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    await run(
      a.accessToken,
      cmd('student.patch', { id: studentId, fields: { notes: 'بيقعد قدام' } }),
      cmd('student.patch', { id: studentId, fields: { discountType: 'custom', discountValue: '25.00' } }),
      // The same again is no change.
      cmd('student.patch', { id: studentId, fields: { discountType: 'custom', discountValue: '25.00' } }),
      cmd('group.patch', { id: groupId, fields: { maxStudents: 40 } }),
      cmd('group.patch', { id: groupId, fields: { pricePerMonth: '300.00' } }),
      cmd('student.create', { id: randomUUID(), cardCode: 'AB12CD34', name: 'معفي من أول يوم', discountType: 'free', exemptionReason: 'father_deceased' }),
      cmd('student.create', { id: randomUUID(), cardCode: 'AB12CD35', name: 'زي غيره' }),
    );
    const items = await list(a.accessToken);
    const terms = items.filter((i) => i.action.endsWith('.terms_changed')).reverse();
    expect(terms.map((i) => [i.action, i.about])).toEqual([
      ['student.terms_changed', { kind: 'student', id: studentId, name: expect.any(String) }],
      ['group.terms_changed', { kind: 'group', id: groupId, name: expect.any(String) }],
      ['student.terms_changed', { kind: 'student', id: expect.any(String), name: 'معفي من أول يوم' }],
    ]);
    expect(terms[0].terms).toEqual({
      before: expect.objectContaining({ discountType: 'none' }),
      after: { discountType: 'custom', discountValue: '25.00', discountIsPercent: true, exemptionReason: null, customMonthlyFee: null },
    });
    expect(terms[1].terms).toEqual({
      before: expect.objectContaining({ billingMode: 'monthly', pricePerMonth: '250.00' }),
      after: expect.objectContaining({ billingMode: 'monthly', pricePerMonth: '300.00' }),
    });
    expect(terms[2].terms).toEqual({ before: null, after: expect.objectContaining({ discountType: 'free', exemptionReason: 'father_deceased' }) });
  });

  it('an invoice cancelled by hand is there, one that a change of the classes cancelled is not', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    await run(
      a.accessToken,
      cmd('invoice.create', { studentId, month }),
      cmd('invoice.cancel', { studentId, month, reason: 'سافر' }),
      cmd('invoice.uncancel', { studentId, month }),
      // A holiday cancels it by itself, and the month back brings it back.
      cmd('billing_calendar.set', { month, percent: 0 }),
      cmd('billing_calendar.set', { month, percent: 100 }),
    );
    const items = (await list(a.accessToken, '?topic=money')).reverse();
    expect(items.map((i) => i.action)).toEqual(['invoice.cancelled', 'invoice.uncancelled', 'billing_calendar.changed', 'billing_calendar.changed']);
    expect(items[0]).toMatchObject({ amount: '250.00', note: 'سافر' });
    expect(items[2]).toMatchObject({ month, from: expect.any(String), to: '0' });
  });

  it('expenses, extras, deletions and assistants, each with its own facts', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    await staffSession(app, a.accessToken, { email: 'h@mail.com', role: 'assistant', displayName: 'كريم' });
    const id = randomUUID();
    await run(
      a.accessToken,
      cmd('expense.save', { id, date: `${month}-01`, category: 'rent', amount: '900.00', note: 'القاعة' }),
      cmd('expense.save', { id, date: `${month}-01`, category: 'rent', amount: '950.00', note: 'القاعة' }),
      cmd('invoice.add_extra', { studentId, month, title: 'ملزمة', amount: '60.00' }),
      cmd('invoice.adjust', { studentId, month, delta: '-50.00', reason: 'أخوه معانا' }),
      cmd('entity.delete', { entity: 'student', id: studentId }),
    );
    const name = (await tdb.owner.query('select name from students where id = $1', [studentId])).rows[0].name;
    const items = await list(a.accessToken);
    // The student is deleted: named still, with nothing to open.
    expect(items[1].about).toEqual({ kind: 'student', id: null, name });
    expect(items.map((i) => [i.action, (i.about as { name: string } | null)?.name ?? null, i.amount, i.from, i.to, i.note, i.detail])).toEqual([
      ['student.deleted', name, null, null, null, null, null],
      ['invoice.adjusted', name, null, '310.00', '260.00', 'أخوه معانا', null],
      ['invoice.extra_added', name, '60.00', null, null, 'ملزمة', null],
      ['expense.saved', null, '950.00', '900.00', null, 'القاعة', 'rent'],
      ['expense.saved', null, '900.00', null, null, 'القاعة', 'rent'],
      ['staff.created', 'كريم', null, null, 'assistant', null, null],
    ]);
    expect(await list(a.accessToken, `?actor=${await idOf('h@mail.com')}`)).toEqual([]);
    expect((await list(a.accessToken, '?topic=settings')).map((i) => i.action)).toEqual(['staff.created']);
    expect((await get(a.accessToken, '?topic=secrets')).status).toBe(400);
  });

  it('an exam: opened, closed, a bonus mark with whose it is, and deleted', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId, groupId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    const examId = randomUUID();
    await run(
      a.accessToken,
      cmd('exam.create', { id: examId, kind: 'paper', groupId, title: 'امتحان الشهر', subject: 'Math', examDate: `${month}-01`, durationMinutes: 30, paperTotal: '20.00' }),
      cmd('exam.set_status', { examId, status: 'ready' }),
      cmd('exam_result.record_paper', { examId, studentId, answers: [], overrideScore: '15.00' }),
      cmd('exam_result.set_bonus', { examId, studentId, bonus: '2.00' }),
      cmd('exam.set_status', { examId, status: 'finished' }),
    );
    const items = (await list(a.accessToken, '?topic=exams')).reverse();
    expect(items.map((i) => [i.action, i.about, i.exam, i.from, i.to])).toEqual([
      ['exam_result.bonus_set', { kind: 'student', id: studentId, name: expect.any(String) }, 'امتحان الشهر', '0.00', '2.00'],
      ['exam.status_changed', { kind: 'exam', id: examId, name: 'امتحان الشهر' }, null, 'ready', 'finished'],
    ]);
    await run(a.accessToken, cmd('entity.delete', { entity: 'exam', id: examId }));
    expect((await list(a.accessToken))[0]).toMatchObject({ action: 'exam.deleted', about: { kind: 'exam', id: null, name: 'امتحان الشهر' } });
  });

  it('in pages, the newest first, and never another teacher’s', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    for (let i = 1; i <= 5; i++) await run(a.accessToken, cmd('invoice.add_extra', { studentId, month, title: `ملزمة ${i}`, amount: '10.00' }));
    const first = (await get(a.accessToken, '?limit=2')).body;
    expect(first.items.map((i: Item) => i.note)).toEqual(['ملزمة 5', 'ملزمة 4']);
    expect(first.next).toBe(first.items[1].id);
    const second = (await get(a.accessToken, `?limit=2&before=${first.next}`)).body;
    expect(second.items.map((i: Item) => i.note)).toEqual(['ملزمة 3', 'ملزمة 2']);
    const last = (await get(a.accessToken, `?limit=2&before=${second.next}`)).body;
    expect(last).toMatchObject({ items: [{ note: 'ملزمة 1' }], next: null });
    // Another teacher sees none of it, and a place in this list means nothing in his.
    expect(await list(b.accessToken)).toEqual([]);
    expect(await list(b.accessToken, `?before=${first.next}`)).toEqual([]);
  });

  it('is for the owner and for who manages the assistants; sums only for who sees payments', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    await run(a.accessToken, cmd('invoice.add_extra', { studentId, month, title: 'ملزمة', amount: '60.00' }), cmd('entity.delete', { entity: 'student', id: studentId }));
    const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier' });
    expect((await get(cashier)).status).toBe(403);
    const manager = await staffSession(app, a.accessToken, { email: 'm@mail.com', role: 'assistant', permissions: ['manage_employees', 'view_students'] });
    const seen = await list(manager);
    expect(seen.map((i) => i.action)).toContain('student.deleted');
    expect(seen.some((i) => i.topic === 'money')).toBe(false);
    expect(await list(manager, '?topic=money')).toEqual([]);
  });

  it('one who was erased has no name here', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price: '250.00' });
    await run(a.accessToken, cmd('student.patch', { id: studentId, fields: { discountType: 'custom', discountValue: '10.00' } }), cmd('student.erase', { id: studentId }));
    const items = await list(a.accessToken);
    const nobody = { kind: 'student', id: null, name: 'طالب اتمسحت بياناته' };
    expect(items.map((i) => [i.action, i.about])).toEqual([
      ['student.erased', nobody],
      ['student.terms_changed', nobody],
    ]);
    expect(items[1].terms).toEqual({ before: null, after: {} });
  });

  it('the list of actions has nothing of the server’s own work', () => {
    for (const action of ['payment.recorded', 'invoice.repriced', 'invoice.generated', 'auth.login', 'adjustment.proposed']) {
      expect(Object.keys(ACTIVITY)).not.toContain(action);
    }
  });
});
