import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { invoiceId } from '../../src/money/money-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyGet, familyToken } from '../support/family';
import { currentCairoMonth, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('invoice.add_extra / invoice.remove_extra', () => {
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
  const day = (n: number) => `${month}-${String(n).padStart(2, '0')}`;
  const one = async (token: string, c: CommandInput) => (await postCommands(app, token, [c])).body.results[0];
  const add = (studentId: string, title = 'ملزمة الباب الأول', amount = '60.00', m = month) => cmd('invoice.add_extra', { studentId, month: m, title, amount });

  async function teacher(opts: { price?: string; mode?: 'monthly' | 'per_session' } = {}) {
    const a = await signupTeacher(app, 'a@mail.com');
    const s = await seedBillableStudent(app, a.accessToken, { price: opts.price ?? '250.00', mode: opts.mode });
    return { token: a.accessToken, tenantId: a.tenantId, userId: a.userId, ...s, invoice: () => invoiceRow(s.studentId) };
  }
  const invoiceRow = async (studentId: string) =>
    (await tdb.owner.query('select status, cancel_reason, gross, adjustments_total, net, session_count, origin from invoices where id = $1', [invoiceId(studentId, month)])).rows[0];
  const extras = async (token: string) =>
    ((await request(app.getHttpServer()).get('/sync/changes?after=0').set({ Authorization: `Bearer ${token}` })).body.changes as { entity: string; data: Record<string, unknown> }[])
      .filter((c) => c.entity === 'invoice_adjustments')
      .map((c) => c.data);

  it('goes on the month under its name, on an invoice made for it when there is none, and tells the parent', async () => {
    const t = await teacher();
    const c = add(t.studentId, '  ملزمة الباب الأول ');
    const id = invoiceId(t.studentId, month);
    const r = await one(t.token, c);
    expect(r).toMatchObject({ status: 'applied', entityId: id, data: { status: 'pending', remaining: '310.00', extraId: c.commandId } });
    expect(await t.invoice()).toMatchObject({ gross: '250.00', adjustments_total: '60.00', net: '310.00', origin: 'manual' });
    // The phone made the row under the command's id already: the feed's is the same one.
    expect(await extras(t.token)).toEqual([
      expect.objectContaining({ id: c.commandId, invoiceId: id, studentId: t.studentId, month, kind: 'manual', delta: '60.00', title: 'ملزمة الباب الأول', note: null, status: 'confirmed', createdBy: t.userId }),
    ]);
    // Sent twice (the answer was lost): one extra.
    expect(await one(t.token, c)).toEqual({ ...r, replayed: true });
    expect((await t.invoice())?.net).toBe('310.00');

    const told = (await tdb.owner.query("select audience, contains_money, body from notifications where kind = 'invoice_extra'")).rows;
    expect(told).toEqual([{ audience: 'parent', contains_money: true, body: expect.stringMatching(/^اتضاف 60\.00 ج\.م على حساب .+: ملزمة الباب الأول\. المطلوب دلوقتي 310\.00 ج\.م\.$/) }]);
    const audit = await tdb.owner.query("select entity_id, data from audit_log where action = 'invoice.extra_added'");
    expect(audit.rows).toEqual([
      { entity_id: id, data: expect.objectContaining({ title: 'ملزمة الباب الأول', amount: '60.00', before: expect.objectContaining({ net: '250.00' }), after: expect.objectContaining({ net: '310.00' }) }) },
    ]);
  });

  it('the parent reads its name and amount, never the note of a plain adjustment; the student reads neither', async () => {
    const t = await teacher();
    await one(t.token, add(t.studentId));
    await one(t.token, add(t.studentId, 'كتاب', '100.00'));
    await one(t.token, cmd('invoice.adjust', { studentId: t.studentId, month, delta: '-10.00', reason: 'الأب زعلان' }));
    const parent = await familyToken(app, t.token, t.studentId, 'parent');
    const student = await familyToken(app, t.token, t.studentId, 'student');
    const money = (await familyGet(app, parent, '/family/money')).body;
    expect(money.invoices[0]).toMatchObject({
      gross: '250.00',
      adjustmentsTotal: '150.00',
      extras: [
        { title: 'ملزمة الباب الأول', amount: '60.00' },
        { title: 'كتاب', amount: '100.00' },
      ],
      net: '400.00',
    });
    expect(JSON.stringify(money)).not.toContain('زعلان');
    for (const path of ['/family/home', '/family/notifications', '/family/notification-preferences']) {
      const text = JSON.stringify((await familyGet(app, student, path)).body);
      expect(text).not.toContain('ملزمة');
      expect(text).not.toContain('invoice_extra');
    }
    expect((await familyGet(app, parent, '/family/notifications')).body.items.map((n: { kind: string }) => n.kind)).toEqual(['invoice_extra', 'invoice_extra']);
  });

  it('taken off, it leaves the invoice and the parent’s list; what was paid for it is credit', async () => {
    const t = await teacher();
    const c = add(t.studentId);
    await one(t.token, c);
    await one(t.token, cmd('payment.record', { studentId: t.studentId, month, amount: '310.00', method: 'cash' }));
    expect(await one(t.token, cmd('invoice.remove_extra', { id: c.commandId }))).toMatchObject({ status: 'applied', data: { status: 'paid', overpaid: '60.00' } });
    expect(await one(t.token, cmd('invoice.remove_extra', { id: c.commandId }))).toMatchObject({ status: 'applied' });
    expect(await t.invoice()).toMatchObject({ net: '250.00', adjustments_total: '0.00' });
    expect((await extras(t.token))[0]).toMatchObject({ id: c.commandId, status: 'dismissed', decidedBy: t.userId });
    const parent = await familyToken(app, t.token, t.studentId, 'parent');
    const money = (await familyGet(app, parent, '/family/money')).body;
    expect([money.invoices[0].extras, money.creditBalance]).toEqual([[], '60.00']);
    expect((await tdb.owner.query("select count(*)::int as n from audit_log where action = 'invoice.extra_removed'")).rows[0].n).toBe(1);
  });

  it('is not taken off below nothing, and only an extra is taken off', async () => {
    const t = await teacher();
    const c = add(t.studentId);
    await one(t.token, c);
    await one(t.token, cmd('invoice.adjust', { studentId: t.studentId, month, delta: '-300.00', reason: 'x' }));
    expect(await one(t.token, cmd('invoice.remove_extra', { id: c.commandId }))).toMatchObject({ status: 'rejected', code: 'net_would_be_negative' });
    const plain = (await extras(t.token)).find((x) => x.title === null)!;
    for (const id of [plain.id as string, randomUUID()]) {
      expect(await one(t.token, cmd('invoice.remove_extra', { id }))).toMatchObject({ status: 'rejected', code: 'not_found' });
    }
    expect((await t.invoice())?.net).toBe('10.00');
  });

  it('refuses what is not an extra, an invoice cancelled by hand, another teacher’s student, and who may not edit invoices', async () => {
    const t = await teacher();
    const ok = { studentId: t.studentId, month, title: 'كتاب', amount: '60.00' };
    for (const bad of [{ ...ok, title: ' ' }, { ...ok, title: 'x'.repeat(61) }, { ...ok, amount: '0.00' }, { ...ok, amount: '-5.00' }, { ...ok, month: currentCairoMonth(3) }, { ...ok, more: 1 }]) {
      expect([bad, (await one(t.token, cmd('invoice.add_extra', bad))).code]).toEqual([bad, 'validation_failed']);
    }
    const u = await signupTeacher(app, 'b@mail.com');
    expect(await one(u.accessToken, cmd('invoice.add_extra', ok))).toMatchObject({ code: 'not_found' });
    const cashier = await staffSession(app, t.token, { email: 'c@mail.com', role: 'cashier', permissions: ['collect_payments', 'view_invoices'] });
    expect(await one(cashier, cmd('invoice.add_extra', ok))).toMatchObject({ code: 'forbidden' });

    await one(t.token, cmd('invoice.create', { studentId: t.studentId, month }));
    await one(t.token, cmd('invoice.cancel', { studentId: t.studentId, month }));
    expect(await one(t.token, cmd('invoice.add_extra', ok))).toMatchObject({ status: 'rejected', code: 'invoice_cancelled' });
    expect(await t.invoice()).toMatchObject({ status: 'cancelled', adjustments_total: '0.00' });
  });

  it('a free student and one without a group owe the extra alone', async () => {
    const t = await teacher();
    await one(t.token, cmd('student.patch', { id: t.studentId, fields: { discountType: 'free', exemptionReason: 'father_deceased' } }));
    expect(await one(t.token, add(t.studentId))).toMatchObject({ data: { status: 'pending', remaining: '60.00' } });
    const loose = randomUUID();
    await one(t.token, cmd('student.create', { id: loose, cardCode: 'ABCD2345', name: 'Loose', joinDate: `${currentCairoMonth(-12)}-01` }));
    expect(await one(t.token, add(loose))).toMatchObject({ status: 'applied', data: { remaining: '60.00' } });
  });

  it('a month that turns into a holiday keeps the extra and nothing else; one that was a holiday takes it', async () => {
    const t = await teacher();
    const holiday = (percent: number) => one(t.token, cmd('billing_calendar.set', { month, percent }));
    await one(t.token, add(t.studentId));
    await holiday(0);
    expect(await t.invoice()).toMatchObject({ status: 'pending', gross: '0.00', net: '60.00' });
    await holiday(100);
    expect(await t.invoice()).toMatchObject({ status: 'pending', gross: '250.00', net: '310.00' });

    const other = randomUUID();
    await one(t.token, cmd('student.create', { id: other, cardCode: 'ABCD2346', name: 'Mona', groupId: t.groupId, joinDate: `${currentCairoMonth(-12)}-01` }));
    await one(t.token, cmd('invoice.create', { studentId: other, month }));
    await holiday(0);
    expect(await invoiceRow(other)).toMatchObject({ status: 'cancelled', cancel_reason: 'holiday' });
    expect(await one(t.token, add(other))).toMatchObject({ status: 'applied', data: { status: 'pending', remaining: '60.00' } });
    await holiday(100);
    expect(await invoiceRow(other)).toMatchObject({ status: 'pending', net: '310.00' });
  });

  it('a student billed by the class owes the extra also without a class', async () => {
    const t = await teacher({ price: '50.00', mode: 'per_session' });
    const mark = (n: number, status: string | null) =>
      one(t.token, status ? cmd('attendance.mark', { studentId: t.studentId, groupId: t.groupId, date: day(n), status }) : cmd('attendance.clear', { studentId: t.studentId, groupId: t.groupId, date: day(n) }));
    // Down to no classes the invoice is cancelled by itself; the extra brings it back.
    await mark(1, 'present');
    await mark(1, null);
    expect(await t.invoice()).toMatchObject({ status: 'cancelled', cancel_reason: 'no_sessions' });
    expect(await one(t.token, add(t.studentId))).toMatchObject({ status: 'applied', data: { remaining: '60.00' } });
    await mark(1, 'present');
    expect(await t.invoice()).toMatchObject({ gross: '50.00', net: '110.00', session_count: 1 });
    await mark(1, null);
    expect(await t.invoice()).toMatchObject({ status: 'pending', gross: '0.00', net: '60.00' });
  });

  it('a taken-off extra is not a dismissed repricing: the next proposal is judged by the last one dismissed', async () => {
    const t = await teacher();
    await one(t.token, cmd('payment.record', { studentId: t.studentId, month, amount: '100.00', method: 'cash' }));
    const price = (p: string) => one(t.token, cmd('group.patch', { id: t.groupId, fields: { pricePerMonth: p } }));
    const open = async () => (await tdb.owner.query("select id, proposed_gross from invoice_adjustments where status = 'proposed'")).rows as { id: string; proposed_gross: string }[];
    await price('300.00');
    await one(t.token, cmd('invoice_adjustment.dismiss', { id: (await open())[0].id }));
    const c = add(t.studentId);
    await one(t.token, c);
    await one(t.token, cmd('invoice.remove_extra', { id: c.commandId }));
    // The same price again: already said no to.
    await one(t.token, cmd('profile.patch', { fields: { siblingDiscountPercent: 11 } }));
    expect(await open()).toEqual([]);
  });
});
