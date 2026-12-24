import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { restoreEventId } from '../../src/money/money-ids';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { currentCairoMonth, invoiceOf, seedBillableStudent } from '../support/money';
import { cmd, CommandInput, postCommands, signupTeacher } from '../support/sync';

/**
 * Ruling R13 (reopen precision): a reopen names the events its device saw (seenEventIds), its
 * effective time is raised past them, and voided_payment conflicts, restores and
 * acknowledgements are per EVENT. Each scenario below fails on the pre-R13 (seenCollected
 * window) model.
 */
describe('reopen precision (R13): per-event voided_payment, restore and acknowledge', () => {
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
  const next = currentCairoMonth(1);
  const day1 = new Date(Date.now() - 2 * 86_400_000).toISOString().slice(0, 10);
  const at = (hhmm: string) => `${day1}T${hhmm}:00.000Z`;
  const minutesAgo = (m: number) => new Date(Date.now() - m * 60_000).toISOString();

  const one = async (token: string, c: CommandInput) => (await postCommands(app, token, [c])).body.results[0];
  const pay = (studentId: string, amount: string, opts: { month?: string; clientTs?: string } = {}) =>
    cmd('payment.record', { studentId, month: opts.month ?? month, amount }, { clientTs: opts.clientTs });
  const reopen = (studentId: string, seen: CommandInput[], seenCollected: string, opts: { month?: string; clientTs?: string } = {}) =>
    cmd('payment.reopen', { studentId, month: opts.month ?? month, seenCollected, seenEventIds: seen.map((c) => c.commandId) }, { clientTs: opts.clientTs });
  const resolve = (id: string, action: string) => cmd('money_conflict.resolve', { id, action });

  const voided = async (studentId: string) =>
    (
      await tdb.owner.query(
        "select id, amount, status, resolution, event_ids, acknowledged_event_ids from money_conflicts where student_id = $1 and kind = 'voided_payment' order by created_at, status",
        [studentId],
      )
    ).rows;
  const openVoided = async (studentId: string) => (await voided(studentId)).filter((r) => r.status === 'open');
  const restores = async (studentId: string) =>
    (await tdb.owner.query("select id, amount, restores_event_id from payment_events where student_id = $1 and method = 'restore' order by received_at", [studentId])).rows;
  /** Money the ledger holds for the student vs cash actually received (restores are not cash). */
  const money = async (studentId: string) => {
    const { rows } = await tdb.owner.query(
      `select (select coalesce(sum(collected - overpaid), 0) from invoices where student_id = $1)
            + coalesce((select balance from student_credits where student_id = $1), 0)
            + (select coalesce(sum(amount), 0) from payment_events where student_id = $1 and kind = 'refund') as held,
              (select coalesce(sum(amount), 0) from payment_events where student_id = $1 and kind = 'payment' and method <> 'restore') as received`,
      [studentId],
    );
    return { held: rows[0].held as string, received: rows[0].received as string };
  };
  /** Tries every possible restore on the student's open voided_payment conflicts. */
  const restoreAll = async (token: string, studentId: string) => {
    for (const c of await openVoided(studentId)) expect(await one(token, resolve(c.id, 'restore_payment'))).toMatchObject({ status: 'applied' });
  };

  async function teacher(price = '300.00') {
    const a = await signupTeacher(app, `t${randomUUID().slice(0, 8)}@mail.com`);
    const { studentId } = await seedBillableStudent(app, a.accessToken, { price });
    return { a, token: a.accessToken, studentId };
  }

  it('(3) mixed cash + credit window: the reopen saw the cash; the credit pays the month again by itself → no conflict, no money creatable', async () => {
    const { a, token, studentId } = await teacher('250.00');
    // 500.00 cash on a 250.00 month → 250.00 credit.
    for (const c of [pay(studentId, '250.00', { clientTs: minutesAgo(30) }), pay(studentId, '250.00', { clientTs: minutesAgo(29) })]) {
      expect(await one(token, c)).toMatchObject({ status: 'applied' });
    }
    // Next month: 150.00 credit applied by a device the reopening one never saw, then 100.00 cash (P) that it did.
    const C = cmd('credit.apply', { studentId, month: next, amount: '150.00' }, { clientTs: minutesAgo(20) });
    const P = pay(studentId, '100.00', { month: next, clientTs: minutesAgo(19) });
    expect(await one(token, C)).toMatchObject({ status: 'applied', data: { status: 'partial', counted: true } });
    expect(await one(token, P)).toMatchObject({ status: 'applied', data: { status: 'paid' } });
    expect(await one(token, reopen(studentId, [P], '100.00', { month: next, clientTs: minutesAgo(10) }))).toMatchObject({
      status: 'applied',
      data: { collected: '0.00' },
    });
    expect(await openVoided(studentId)).toEqual([]);
    // Only the cash was undone on purpose, so the whole 250.00 of credit goes to the month that is open again.
    expect(await invoiceOf(tdb, a.tenantId, studentId, next)).toMatchObject({ status: 'paid', collected: '250.00' });
    expect((await tdb.owner.query('select balance from student_credits where student_id = $1', [studentId])).rows).toEqual([{ balance: '0.00' }]);
    await restoreAll(token, studentId);
    expect(await restores(studentId)).toEqual([]);
    // The reopen knowingly voided the 100.00 cash: held = 500.00 of 600.00 received, never more.
    expect(await money(studentId)).toEqual({ held: '500.00', received: '600.00' });
  });

  it('(4) an older reopen arriving late (B seen [] at 10:00 after A seen [P1] at 11:00) → no false conflict, nothing restorable', async () => {
    for (const order of [['P1', 'A', 'B'], ['P1', 'B', 'A'], ['A', 'B', 'P1'], ['B', 'P1', 'A']]) {
      const { a, token, studentId } = await teacher();
      const P1 = pay(studentId, '100.00', { clientTs: at('09:00') });
      const c: Record<string, CommandInput> = {
        P1,
        B: reopen(studentId, [], '0.00', { clientTs: at('10:00') }),
        A: reopen(studentId, [P1], '100.00', { clientTs: at('11:00') }),
      };
      for (const k of order) expect(await one(token, c[k])).toMatchObject({ status: 'applied' });
      expect(await openVoided(studentId)).toEqual([]);
      expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '0.00', status: 'pending' });
      await restoreAll(token, studentId);
      expect(await restores(studentId)).toEqual([]);
    }
  });

  it('(5) acknowledge → hand re-record → a late voided payment → restore restores only the new event', async () => {
    const { a, token, studentId } = await teacher();
    const P0 = pay(studentId, '100.00', { clientTs: at('09:00') });
    expect(await one(token, P0)).toMatchObject({ status: 'applied' });
    // The reopening device never saw P0 → conflict {P0}.
    expect(await one(token, reopen(studentId, [], '0.00', { clientTs: at('10:00') }))).toMatchObject({ status: 'applied', data: { collected: '0.00' } });
    const [c1] = await openVoided(studentId);
    expect(c1).toMatchObject({ amount: '100.00', event_ids: [P0.commandId] });
    // The feed carries the conflict's event ids.
    const feed = await request(app.getHttpServer()).get('/sync/changes?after=0&limit=1000').set({ Authorization: `Bearer ${token}` });
    expect(feed.body.changes.find((x: { id: string }) => x.id === c1.id)).toMatchObject({
      entity: 'money_conflicts',
      data: { kind: 'voided_payment', amount: '100.00', eventIds: [P0.commandId], acknowledgedEventIds: null },
    });

    // Staff accept it as handled outside the system and record the 100.00 again by hand.
    expect(await one(token, resolve(c1.id, 'acknowledge'))).toMatchObject({ status: 'applied', data: { resolution: 'acknowledged' } });
    expect(await one(token, pay(studentId, '100.00'))).toMatchObject({ status: 'applied', data: { collected: '100.00' } });
    expect(await openVoided(studentId)).toEqual([]);

    // A late payment older than the reopen: the new conflict holds only it.
    const P2 = pay(studentId, '50.00', { clientTs: at('09:30') });
    expect(await one(token, P2)).toMatchObject({ status: 'applied', data: { collected: '100.00' } });
    const [c2] = await openVoided(studentId);
    expect(c2).toMatchObject({ amount: '50.00', event_ids: [P2.commandId] });

    const r = resolve(c2.id, 'restore_payment');
    expect(await one(token, r)).toMatchObject({ status: 'applied', data: { resolution: 'payment_restored', restoredPaymentEventIds: [restoreEventId(r.commandId, P2.commandId)] } });
    expect(await restores(studentId)).toEqual([{ id: restoreEventId(r.commandId, P2.commandId), amount: '50.00', restores_event_id: P2.commandId }]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '150.00' });
    expect(await openVoided(studentId)).toEqual([]);
    expect(await voided(studentId)).toEqual([
      expect.objectContaining({ id: c1.id, resolution: 'acknowledged', acknowledged_event_ids: [P0.commandId] }),
      expect.objectContaining({ id: c2.id, resolution: 'payment_restored', event_ids: [P2.commandId] }),
    ]);
    // Held 150.00 (re-recorded 100.00 + restored 50.00) of 250.00 received: P0's 100.00 was the acknowledged duplicate.
    expect(await money(studentId)).toEqual({ held: '150.00', received: '250.00' });
  });

  it('restore twice: a replay, a second resolve and a second restore row of the same event append nothing', async () => {
    const { a, token, studentId } = await teacher();
    const P0 = pay(studentId, '100.00', { clientTs: at('09:00') });
    expect(await one(token, P0)).toMatchObject({ status: 'applied' });
    expect(await one(token, reopen(studentId, [], '0.00', { clientTs: at('10:00') }))).toMatchObject({ status: 'applied' });
    const [c] = await openVoided(studentId);
    const r = resolve(c.id, 'restore_payment');
    expect(await one(token, r)).toMatchObject({ status: 'applied' });
    expect(await one(token, r)).toMatchObject({ status: 'applied', replayed: true });
    expect(await one(token, resolve(c.id, 'restore_payment'))).toMatchObject({ status: 'rejected', code: 'conflict_not_open' });
    expect(await restores(studentId)).toHaveLength(1);
    // The database itself refuses a second restore of the same event (partial unique index).
    const err = await tdb.owner
      .query(
        `insert into payment_events (id, tenant_id, student_id, invoice_id, month, kind, amount, method, client_ts, effective_ts, actor_id, restores_event_id)
         select $1, tenant_id, student_id, invoice_id, month, 'payment', amount, 'restore', now(), now(), actor_id, id from payment_events where id = $2`,
        [randomUUID(), P0.commandId],
      )
      .catch((e: { code: string }) => e);
    expect(err).toMatchObject({ code: '23505' });
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '100.00' });
  });

  it('a later reopen voiding a restore unseen flags the restore event itself; restoring it re-adds it once', async () => {
    const { a, token, studentId } = await teacher();
    const P0 = pay(studentId, '100.00', { clientTs: at('09:00') });
    expect(await one(token, P0)).toMatchObject({ status: 'applied' });
    expect(await one(token, reopen(studentId, [], '0.00', { clientTs: at('10:00') }))).toMatchObject({ status: 'applied' });
    const r1 = resolve((await openVoided(studentId))[0].id, 'restore_payment');
    expect(await one(token, r1)).toMatchObject({ status: 'applied' });
    const s1 = restoreEventId(r1.commandId, P0.commandId);
    // A reopen (ahead of the server-stamped restore) that did not see the restore.
    const ahead = new Date(Date.now() + 60_000).toISOString();
    expect(await one(token, reopen(studentId, [], '0.00', { clientTs: ahead }))).toMatchObject({ status: 'applied', data: { collected: '0.00' } });
    const [c2] = await openVoided(studentId);
    expect(c2).toMatchObject({ amount: '100.00', event_ids: [s1] });
    const r2 = resolve(c2.id, 'restore_payment');
    expect(await one(token, r2)).toMatchObject({ status: 'applied' });
    expect(await restores(studentId)).toEqual([
      { id: s1, amount: '100.00', restores_event_id: P0.commandId },
      { id: restoreEventId(r2.commandId, s1), amount: '100.00', restores_event_id: s1 },
    ]);
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '100.00' });
    expect(await money(studentId)).toEqual({ held: '100.00', received: '100.00' });
  });

  it('(10) a device clock 2 h behind: the reopen still voids the events it saw (effective_ts raised past them), no conflict', async () => {
    const { a, token, studentId } = await teacher();
    const P = pay(studentId, '120.00', { clientTs: minutesAgo(1) });
    expect(await one(token, P)).toMatchObject({ status: 'applied', data: { collected: '120.00' } });
    const R = reopen(studentId, [P], '120.00', { clientTs: minutesAgo(121) });
    expect(await one(token, R)).toMatchObject({ status: 'applied', data: { collected: '0.00', status: 'pending' } });
    // Stored: the clamped client time; the invoice's derived lastReopenTs is 1 ms after P (R15).
    const { rows } = await tdb.owner.query(
      `select r.effective_ts as stored, i.last_reopen_ts - p.effective_ts as gap, r.seen_event_ids
         from payment_events r, payment_events p, invoices i where r.id = $1 and p.id = $2 and i.id = r.invoice_id`,
      [R.commandId, P.commandId],
    );
    expect(rows).toEqual([{ stored: new Date(R.clientTs), gap: { milliseconds: 1 }, seen_event_ids: [P.commandId] }]);
    expect(await openVoided(studentId)).toEqual([]);
    // A payment after the reopen counts.
    expect(await one(token, pay(studentId, '300.00'))).toMatchObject({ status: 'applied', data: { collected: '300.00', status: 'paid' } });
    expect(await invoiceOf(tdb, a.tenantId, studentId, month)).toMatchObject({ collected: '300.00' });
  });

  it('R15: a seen payment that reaches the server after its reopen (with a later clock) is still voided and seen; both orders identical', async () => {
    const states: string[] = [];
    for (const order of [['R', 'P'], ['P', 'R']]) {
      const { a, token, studentId } = await teacher();
      // Device D (clock behind) recorded P and reopened having seen it; P's own clock time is later than R's.
      const P = pay(studentId, '120.00', { clientTs: minutesAgo(1) });
      const R = reopen(studentId, [P], '120.00', { clientTs: minutesAgo(30) });
      const c: Record<string, CommandInput> = { P, R };
      for (const k of order) expect(await one(token, c[k])).toMatchObject({ status: 'applied' });
      const inv = (await invoiceOf(tdb, a.tenantId, studentId, month))!;
      const pTs = (await tdb.owner.query('select effective_ts from payment_events where id = $1', [P.commandId])).rows[0].effective_ts as Date;
      expect(inv).toMatchObject({ collected: '0.00', status: 'pending' });
      expect(inv.last_reopen_ts!.getTime()).toBe(pTs.getTime() + 1);
      expect(await openVoided(studentId)).toEqual([]);
      states.push(JSON.stringify({ collected: inv.collected, status: inv.status, open: (await openVoided(studentId)).length }));
    }
    expect(new Set(states).size).toBe(1);
  });

  it('seenEventIds: required, ≤ 200 uuids, lowercased; ids of other invoices or unknown ids are stored but never raise the reopen time', async () => {
    const { token, studentId } = await teacher();
    const base = { studentId, month, seenCollected: '0.00' };
    expect(await one(token, cmd('payment.reopen', base))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(token, cmd('payment.reopen', { ...base, seenEventIds: ['nope'] }))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
    expect(await one(token, cmd('payment.reopen', { ...base, seenEventIds: Array.from({ length: 201 }, () => randomUUID()) }))).toMatchObject({
      status: 'rejected',
      code: 'validation_failed',
    });

    // A payment on next month (another invoice), dated in the future-ish: listing it must not move this reopen.
    const other = pay(studentId, '10.00', { month: next, clientTs: new Date(Date.now() + 60_000).toISOString() });
    expect(await one(token, other)).toMatchObject({ status: 'applied' });
    const unknown = randomUUID();
    const clientTs = minutesAgo(5);
    const R = cmd('payment.reopen', { ...base, seenEventIds: [other.commandId.toUpperCase(), unknown] }, { clientTs });
    expect(await one(token, R)).toMatchObject({ status: 'applied' });
    const { rows } = await tdb.owner.query('select effective_ts, seen_event_ids from payment_events where id = $1', [R.commandId]);
    expect(rows).toEqual([{ effective_ts: new Date(clientTs), seen_event_ids: [other.commandId, unknown] }]);
  });
});
