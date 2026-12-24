import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import type { Transaction } from 'kysely';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import type { DB } from '../../src/db/schema';
import { InvoiceLedger } from '../../src/money/invoice-ledger.service';
import { invoiceId } from '../../src/money/money-ids';
import { SyncWriter } from '../../src/sync/sync-writer';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

type FeedEntry = { seq: number; entity: string; id: string; op: string; data: Record<string, unknown> | null };

describe('invoice ledger (DB)', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let ledger: InvoiceLedger;
  let writer: SyncWriter;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
    ledger = app.get(InvoiceLedger);
    writer = app.get(SyncWriter);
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

  const http = () => request(app.getHttpServer());
  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  const feed = async (token: string, after = 0) => (await http().get(`/sync/changes?after=${after}`).set(bearer(token))).body as { changes: FeedEntry[]; next: number };
  const head = async (token: string) => (await feed(token)).next;
  const code = () => Array.from({ length: 8 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[Math.floor(Math.random() * 32)]).join('');

  /** A teacher with one 250.00 monthly group and one student in it. */
  async function setup() {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = randomUUID();
    const studentId = randomUUID();
    expect(
      await one(a.accessToken, 'group.create', { id: groupId, name: 'Math A', subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', pricePerMonth: '250.00' }),
    ).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'student.create', { id: studentId, cardCode: code(), name: 'Omar', groupId, joinDate: '2026-09-01' })).toMatchObject({
      status: 'applied',
    });
    return { a, groupId, studentId, actor: { type: 'staff' as const, id: a.userId } };
  }

  const run = <T>(tenantId: string, fn: (trx: Transaction<DB>) => Promise<T>) => writer.run(tenantId, fn);

  async function addEvent(
    trx: Transaction<DB>,
    tenantId: string,
    e: { studentId: string; invoiceId: string | null; month?: string; kind: 'payment' | 'credit' | 'reopen' | 'refund'; amount: string | null; seen?: string; seenIds?: string[]; ts: string; actorId: string },
  ): Promise<string> {
    const id = randomUUID();
    await trx
      .insertInto('payment_events')
      .values({
        id,
        tenant_id: tenantId,
        student_id: e.studentId,
        invoice_id: e.invoiceId,
        month: e.invoiceId ? (e.month ?? '2026-11') : null,
        kind: e.kind,
        amount: e.amount,
        method: e.kind === 'payment' ? 'cash' : null,
        seen_collected: e.kind === 'reopen' ? (e.seen ?? '0.00') : null,
        seen_event_ids: e.kind === 'reopen' ? JSON.stringify(e.seenIds ?? []) : null,
        client_ts: e.ts,
        effective_ts: e.ts,
        actor_id: e.actorId,
      })
      .execute();
    return id;
  }

  /** Two 250.00 payments on the 250.00 November invoice, then recompute. */
  /** November paid in full to the teacher, and again to his cashier. */
  async function overpaid() {
    const ctx = await setup();
    const { a, studentId, actor } = ctx;
    await staffSession(app, a.accessToken, { email: 'second@mail.com', role: 'cashier' });
    const second = (await tdb.owner.query("select id from staff_users where email = 'second@mail.com'")).rows[0].id as string;
    const inv = (await run(a.tenantId, (trx) => ledger.ensureInvoice(trx, a.tenantId, studentId, '2026-11', 'manual'))).result!;
    const ids: string[] = [];
    const { result } = await run(a.tenantId, async (trx) => {
      for (const [ts, actorId] of [
        ['2026-11-25T09:00:00Z', a.userId],
        ['2026-11-25T09:05:00Z', second],
      ]) {
        ids.push(await addEvent(trx, a.tenantId, { studentId, invoiceId: inv.id, kind: 'payment', amount: '250.00', ts, actorId }));
      }
      return ledger.recompute(trx, a.tenantId, inv.id, actor);
    });
    return { ...ctx, inv, paymentIds: ids, recomputed: result };
  }

  it('ensureInvoice creates the deterministic invoice once; net, issued and due dates from the billing rules', async () => {
    const { a, studentId, groupId } = await setup();
    const first = await run(a.tenantId, (trx) => ledger.ensureInvoice(trx, a.tenantId, studentId, '2026-11', 'manual'));
    expect(first.result).toEqual({ id: invoiceId(studentId, '2026-11'), created: true });
    const second = await run(a.tenantId, (trx) => ledger.ensureInvoice(trx, a.tenantId, studentId, '2026-11', 'manual'));
    expect(second.result).toEqual({ id: invoiceId(studentId, '2026-11'), created: false });
    expect(second.seq).toBe(first.seq);

    const { rows } = await tdb.owner.query(
      `select id, group_id, mode, gross, discount, net, collected, status, origin, session_count,
              to_char(issued_on, 'YYYY-MM-DD') as issued_on, to_char(due_on, 'YYYY-MM-DD') as due_on
       from invoices`,
    );
    expect(rows).toEqual([
      {
        id: invoiceId(studentId, '2026-11'), group_id: groupId, mode: 'monthly', gross: '250.00', discount: '0.00', net: '250.00', collected: '0.00',
        status: 'pending', origin: 'manual', session_count: null, issued_on: '2026-11-25', due_on: '2026-11-30',
      },
    ]);
    const audit = await tdb.owner.query("select actor_type, entity_id, data from audit_log where action = 'invoice.created'");
    expect(audit.rows).toEqual([
      expect.objectContaining({ actor_type: 'system', entity_id: invoiceId(studentId, '2026-11'), data: expect.objectContaining({ before: null, after: { gross: '250.00', discount: '0.00', net: '250.00', collected: '0.00', status: 'pending' } }) }),
    ]);
  });

  it('ensureInvoice: unbillable → null (or zero amounts with allowUnbillable); per-session counts present/late; skipEmptySessions', async () => {
    const { a, studentId, groupId } = await setup();
    const loner = randomUUID();
    await one(a.accessToken, 'student.create', { id: loner, cardCode: code(), name: 'No group' });
    expect((await run(a.tenantId, (trx) => ledger.ensureInvoice(trx, a.tenantId, loner, '2026-11', 'job'))).result).toBeNull();
    const forced = await run(a.tenantId, (trx) => ledger.ensureInvoice(trx, a.tenantId, loner, '2026-11', 'payment', { allowUnbillable: true }));
    expect(forced.result).toEqual({ id: invoiceId(loner, '2026-11'), created: true });
    expect((await tdb.owner.query('select mode, gross, net from invoices where student_id = $1', [loner])).rows).toEqual([{ mode: 'monthly', gross: '0.00', net: '0.00' }]);

    await one(a.accessToken, 'group.patch', { id: groupId, fields: { billingMode: 'per_session', pricePerSession: '75.50' } });
    expect((await run(a.tenantId, (trx) => ledger.ensureInvoice(trx, a.tenantId, studentId, '2026-10', 'job', { skipEmptySessions: true }))).result).toBeNull();
    await tdb.owner.query(
      `insert into attendance(id, tenant_id, student_id, group_id, date, status, marked_by) values
         ($1, $4, $5, $6, '2026-10-01', 'present', $7), ($2, $4, $5, $6, '2026-10-08', 'late', $7), ($3, $4, $5, $6, '2026-10-15', 'absent', $7)`,
      [randomUUID(), randomUUID(), randomUUID(), a.tenantId, studentId, groupId, a.userId],
    );
    expect((await run(a.tenantId, (trx) => ledger.ensureInvoice(trx, a.tenantId, studentId, '2026-10', 'job', { skipEmptySessions: true }))).result).toMatchObject({ created: true });
    expect((await tdb.owner.query("select mode, session_count, gross from invoices where month = '2026-10'")).rows).toEqual([{ mode: 'per_session', session_count: 2, gross: '151.00' }]);
    expect((await tdb.owner.query("select count(*)::int as n from audit_log where action = 'invoice.generated'")).rows).toEqual([{ n: 1 }]);
  });

  it('the schema rejects a negative net, a discount above gross and an amount-less payment (23514)', async () => {
    const { a, studentId } = await setup();
    const insert = (gross: number, discount: number, adj: number) =>
      tdb.owner.query(
        `insert into invoices(id, tenant_id, student_id, month, mode, pricing, gross, discount, adjustments_total, issued_on, due_on, origin)
         values ($1, $2, $3, '2026-11', 'monthly', '{}', $4, $5, $6, '2026-11-25', '2026-11-30', 'manual')`,
        [randomUUID(), a.tenantId, studentId, gross, discount, adj],
      );
    await expect(insert(250, 0, -300)).rejects.toMatchObject({ code: '23514' });
    await expect(insert(250, 300, 0)).rejects.toMatchObject({ code: '23514' });
    await insert(250, 0, 0);
    const inv = (await tdb.owner.query('select id from invoices')).rows[0].id;
    await expect(
      tdb.owner.query(
        `insert into payment_events(id, tenant_id, student_id, invoice_id, month, kind, amount, client_ts, effective_ts, actor_id)
         values ($1, $2, $3, $4, '2026-11', 'payment', null, now(), now(), $5)`,
        [randomUUID(), a.tenantId, studentId, inv, a.userId],
      ),
    ).rejects.toMatchObject({ code: '23514' });
  });

  it('250.00 taken by two people on 250.00 → paid, overpaid 250.00, credit 250.00, one open overpayment conflict; recompute again adds no seq', async () => {
    const { a, studentId, inv, recomputed } = await overpaid();
    expect(recomputed).toEqual({
      before: { gross: '250.00', discount: '0.00', net: '250.00', collected: '0.00', status: 'pending' },
      after: { gross: '250.00', discount: '0.00', net: '250.00', collected: '500.00', status: 'paid' },
    });
    expect((await tdb.owner.query('select status, collected, overpaid from invoices')).rows).toEqual([{ status: 'paid', collected: '500.00', overpaid: '250.00' }]);
    expect((await tdb.owner.query('select student_id, balance from student_credits')).rows).toEqual([{ student_id: studentId, balance: '250.00' }]);
    const conflicts = await tdb.owner.query('select kind, invoice_id, amount, status from money_conflicts');
    expect(conflicts.rows).toEqual([{ kind: 'overpayment', invoice_id: inv.id, amount: '250.00', status: 'open' }]);
    expect((await tdb.owner.query("select count(*)::int as n from audit_log where action = 'money_conflict.raised'")).rows).toEqual([{ n: 1 }]);

    const before = await head(a.accessToken);
    const again = await run(a.tenantId, (trx) => ledger.recompute(trx, a.tenantId, inv.id, { type: 'system' }));
    expect(again.seq).toBe(before);
    expect(again.result.before).toEqual(again.result.after);
    expect(await head(a.accessToken)).toBe(before);
    expect((await tdb.owner.query('select count(*)::int as n from money_conflicts')).rows).toEqual([{ n: 1 }]);
    expect((await tdb.owner.query("select count(*)::int as n from audit_log where action = 'money_conflict.raised'")).rows).toEqual([{ n: 1 }]);

    // Even a raw no-op UPDATE (generated `net` is NULL in BEFORE triggers) neither bumps updated_at nor the seq.
    const stamp = (await tdb.owner.query('select updated_at from invoices')).rows[0].updated_at;
    await run(a.tenantId, (trx) => trx.updateTable('invoices').set({ collected: '500.00', status: 'paid' }).where('id', '=', inv.id).execute());
    expect(await head(a.accessToken)).toBe(before);
    expect((await tdb.owner.query('select updated_at from invoices')).rows[0].updated_at).toEqual(stamp);
    await run(a.tenantId, (trx) => trx.updateTable('invoices').set({ adjustments_total: '10.00' }).where('id', '=', inv.id).execute());
    expect(await head(a.accessToken)).toBe(before + 1);
  });

  it('a reopen voiding both payments clears the overpayment conflict and the credit', async () => {
    const { a, studentId, inv, actor, paymentIds } = await overpaid();
    await run(a.tenantId, async (trx) => {
      await addEvent(trx, a.tenantId, { studentId, invoiceId: inv.id, kind: 'reopen', amount: null, seen: '500.00', seenIds: paymentIds, ts: '2026-11-26T09:00:00Z', actorId: a.userId });
      return ledger.recompute(trx, a.tenantId, inv.id, actor);
    });
    expect((await tdb.owner.query('select status, collected, overpaid, last_reopen_ts from invoices')).rows).toEqual([
      { status: 'pending', collected: '0.00', overpaid: '0.00', last_reopen_ts: new Date('2026-11-26T09:00:00Z') },
    ]);
    expect((await tdb.owner.query('select balance from student_credits')).rows).toEqual([{ balance: '0.00' }]);
    expect((await tdb.owner.query('select status, resolution, resolved_by from money_conflicts')).rows).toEqual([
      { status: 'resolved', resolution: 'cleared', resolved_by: a.userId },
    ]);
  });

  it('credit spent beyond the balance and refunds drive the signed balance and the credit_overdrawn conflict', async () => {
    const { a, studentId, inv, actor } = await overpaid();
    // 250.00 credit available; spend 100.00 on December, refund 200.00 → balance -50.00.
    const dec = (await run(a.tenantId, (trx) => ledger.ensureInvoice(trx, a.tenantId, studentId, '2026-12', 'manual'))).result!;
    await run(a.tenantId, async (trx) => {
      await addEvent(trx, a.tenantId, { studentId, invoiceId: dec.id, month: '2026-12', kind: 'credit', amount: '100.00', ts: '2026-12-01T09:00:00Z', actorId: a.userId });
      await addEvent(trx, a.tenantId, { studentId, invoiceId: null, kind: 'refund', amount: '200.00', ts: '2026-12-01T09:00:00Z', actorId: a.userId });
      await ledger.recompute(trx, a.tenantId, dec.id, actor);
    });
    expect((await tdb.owner.query('select balance from student_credits')).rows).toEqual([{ balance: '-50.00' }]);
    expect((await tdb.owner.query("select amount, status from money_conflicts where kind = 'credit_overdrawn'")).rows).toEqual([{ amount: '50.00', status: 'open' }]);

    // Reopening December voids the credit event → balance back to 50.00, conflict cleared.
    await run(a.tenantId, async (trx) => {
      await addEvent(trx, a.tenantId, { studentId, invoiceId: dec.id, month: '2026-12', kind: 'reopen', amount: null, seen: '100.00', ts: '2026-12-02T09:00:00Z', actorId: a.userId });
      await ledger.recompute(trx, a.tenantId, dec.id, actor);
    });
    expect((await tdb.owner.query('select balance from student_credits')).rows).toEqual([{ balance: '50.00' }]);
    expect((await tdb.owner.query("select status, resolution from money_conflicts where kind = 'credit_overdrawn'")).rows).toEqual([{ status: 'resolved', resolution: 'cleared' }]);
    expect(inv.id).not.toBe(dec.id);
  });

  it('the feed carries money entities with their views; a cashier without view_payments gets invoices only, the preset cashier all', async () => {
    const { a, studentId, groupId, inv, paymentIds } = await overpaid();
    const { changes } = await feed(a.accessToken);
    const money = changes.filter((c) => ['invoices', 'payment_events', 'student_credits', 'money_conflicts'].includes(c.entity));
    expect(money.map((c) => c.entity).sort()).toEqual(['invoices', 'money_conflicts', 'payment_events', 'payment_events', 'student_credits']);

    const invoice = money.find((c) => c.entity === 'invoices')!;
    expect(invoice).toMatchObject({ id: inv.id, op: 'upsert' });
    expect(invoice.data).toEqual({
      id: inv.id, studentId, month: '2026-11', groupId, mode: 'monthly', sessionCount: null,
      pricing: expect.objectContaining({ mode: 'monthly', groupId, unitPrice: '250.00' }),
      gross: '250.00', discount: '0.00', adjustmentsTotal: '0.00', net: '250.00', collected: '500.00', overpaid: '250.00', remaining: '0.00',
      status: 'paid', lastReopenTs: null, issuedOn: '2026-11-25', dueOn: '2026-11-30', origin: 'manual', cancelledAt: null, cancelReason: null,
      updatedAt: expect.any(String),
    });

    const pay = money.find((c) => c.entity === 'payment_events' && c.id === paymentIds[0])!;
    expect(pay.data).toEqual({
      id: paymentIds[0], studentId, invoiceId: inv.id, month: '2026-11', kind: 'payment', amount: '250.00', method: 'cash', note: null, seenCollected: null,
      seenEventIds: null, restoresEventId: null,
      clientTs: '2026-11-25T09:00:00.000Z', effectiveTs: '2026-11-25T09:00:00.000Z', receivedAt: expect.any(String), actorId: a.userId,
    });
    expect(money.find((c) => c.entity === 'student_credits')).toMatchObject({ id: studentId, data: { studentId, balance: '250.00' } });
    const conflict = money.find((c) => c.entity === 'money_conflicts')!;
    expect(conflict.data).toEqual({
      id: conflict.id, studentId, invoiceId: inv.id, kind: 'overpayment', amount: '250.00', paymentEventId: null,
      status: 'open', resolution: null, resolvedBy: null, resolvedAt: null, acknowledgedAmount: null,
      eventIds: null, acknowledgedEventIds: null, createdAt: expect.any(String),
    });

    // A custom set without view_payments (the presets include it since R15).
    const cashier = await staffSession(app, a.accessToken, { email: 'cash@mail.com', role: 'cashier', permissions: ['view_invoices', 'collect_payments'] });
    const preset = await staffSession(app, a.accessToken, { email: 'cash2@mail.com', role: 'cashier' });
    expect((await feed(preset)).changes.map((c) => c.entity)).toEqual(expect.arrayContaining(['invoices', 'payment_events', 'money_conflicts', 'student_credits']));
    const seen = (await feed(cashier)).changes.filter((c) => ['invoices', 'payment_events', 'student_credits', 'money_conflicts', 'billing_calendar'].includes(c.entity));
    expect(seen.map((c) => c.entity)).toEqual(['invoices']);
  });

  it('billing_calendar rows are synced with {id, month, percent} and percent is bounded 0..100', async () => {
    const { a } = await setup();
    const id = randomUUID();
    await run(a.tenantId, (trx) => trx.insertInto('billing_calendar').values({ id, tenant_id: a.tenantId, month: '2026-08', percent: 0 }).execute());
    const entry = (await feed(a.accessToken)).changes.find((c) => c.entity === 'billing_calendar');
    expect(entry).toMatchObject({ id, data: { id, month: '2026-08', percent: 0 } });
    await expect(
      tdb.owner.query("insert into billing_calendar(id, tenant_id, month, percent) values ($1, $2, '2026-09', 101)", [randomUUID(), a.tenantId]),
    ).rejects.toMatchObject({ code: '23514' });
  });
});
