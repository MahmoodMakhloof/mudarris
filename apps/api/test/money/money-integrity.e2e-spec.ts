import { randomUUID } from 'node:crypto';
import { createTestDb, TestDb } from '../support/db';

/** 0017_money_integrity: money rows can never point at another student's invoice or month; cancel is consistent. */
describe('money integrity constraints (DB)', () => {
  let db: TestDb;

  beforeAll(async () => {
    db = await createTestDb();
  }, 120_000);
  afterAll(async () => {
    await db?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await db.truncate();
  });

  /** One tenant, one staff user, two students; an invoice for student s1 in 2026-11. */
  async function seed() {
    const [t, u, s1, s2, inv] = [randomUUID(), randomUUID(), randomUUID(), randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [t, 'T']);
    await db.owner.query("insert into staff_users(id, email, password_hash, display_name) values ($1, 'i@x.com', 'h', 'U')", [u]);
    await db.owner.query("insert into students(id, tenant_id, name, card_code) values ($1, $3, 's1', 'c1'), ($2, $3, 's2', 'c2')", [s1, s2, t]);
    await db.owner.query(
      `insert into invoices(id, tenant_id, student_id, month, mode, pricing, gross, discount, issued_on, due_on, origin)
       values ($1, $2, $3, '2026-11', 'monthly', '{}', 250, 0, '2026-11-25', '2026-11-30', 'manual')`,
      [inv, t, s1],
    );
    return { t, u, s1, s2, inv };
  }

  const event = (x: { t: string; u: string; student: string; inv: string | null; month: string | null; kind?: string; amount?: number | null }) =>
    db.owner.query(
      `insert into payment_events(id, tenant_id, student_id, invoice_id, month, kind, amount, seen_collected, seen_event_ids, client_ts, effective_ts, actor_id)
       values ($1, $2, $3, $4, $5, $6, $7, $8, $9, now(), now(), $10)`,
      [
        randomUUID(), x.t, x.student, x.inv, x.month, x.kind ?? 'payment', x.amount === undefined ? 100 : x.amount,
        x.kind === 'reopen' ? 0 : null, x.kind === 'reopen' ? '[]' : null, x.u,
      ],
    );

  it('a payment or credit event for another student than the invoice\'s fails the composite FK (23503)', async () => {
    const { t, u, s1, s2, inv } = await seed();
    await expect(event({ t, u, student: s2, inv, month: '2026-11' })).rejects.toMatchObject({ code: '23503' });
    await expect(event({ t, u, student: s2, inv, month: '2026-11', kind: 'credit' })).rejects.toMatchObject({ code: '23503' });
    await expect(event({ t, u, student: s2, inv, month: '2026-11', kind: 'reopen', amount: null })).rejects.toMatchObject({ code: '23503' });
    await event({ t, u, student: s1, inv, month: '2026-11' });
    // A refund is student-level (no invoice, no month): the FK is skipped (MATCH SIMPLE).
    await event({ t, u, student: s2, inv: null, month: null, kind: 'refund' });
  });

  it('an event month must be its invoice month (23503) and is present iff the invoice is (23514)', async () => {
    const { t, u, s1, inv } = await seed();
    await expect(event({ t, u, student: s1, inv, month: '2026-12' })).rejects.toMatchObject({ code: '23503' });
    await expect(event({ t, u, student: s1, inv, month: null })).rejects.toMatchObject({ code: '23514' });
    await expect(event({ t, u, student: s1, inv: null, month: '2026-11', kind: 'refund' })).rejects.toMatchObject({ code: '23514' });
  });

  it('seen_collected and seen_event_ids (an array of ≤ 200) are required on a reopen and forbidden on other kinds (23514)', async () => {
    const { t, u, s1, inv } = await seed();
    const insert = (kind: string, amount: number | null, seen: number | null, ids: string | null = kind === 'reopen' ? '[]' : null) =>
      db.owner.query(
        `insert into payment_events(id, tenant_id, student_id, invoice_id, month, kind, amount, seen_collected, seen_event_ids, client_ts, effective_ts, actor_id)
         values ($1, $2, $3, $4, '2026-11', $5, $6, $7, $8, now(), now(), $9)`,
        [randomUUID(), t, s1, inv, kind, amount, seen, ids, u],
      );
    await expect(insert('reopen', null, null)).rejects.toMatchObject({ code: '23514' });
    await expect(insert('payment', 10, 0)).rejects.toMatchObject({ code: '23514' });
    await expect(insert('reopen', null, -1)).rejects.toMatchObject({ code: '23514' });
    await expect(insert('reopen', null, 0, null)).rejects.toMatchObject({ code: '23514' });
    await expect(insert('reopen', null, 0, '{}')).rejects.toMatchObject({ code: '23514' });
    await expect(insert('reopen', null, 0, JSON.stringify(Array.from({ length: 201 }, () => randomUUID())))).rejects.toMatchObject({ code: '23514' });
    await expect(insert('payment', 10, null, '[]')).rejects.toMatchObject({ code: '23514' });
    await insert('reopen', null, 0);
  });

  it('a restore points at a payment event of the same invoice (23503), exactly once (23505), and only a restore does (23514)', async () => {
    const { t, u, s1, inv } = await seed();
    const other = randomUUID();
    await db.owner.query(
      `insert into invoices(id, tenant_id, student_id, month, mode, pricing, gross, discount, issued_on, due_on, origin)
       values ($1, $2, $3, '2026-12', 'monthly', '{}', 250, 0, '2026-12-25', '2026-12-31', 'manual')`,
      [other, t, s1],
    );
    const pay = randomUUID();
    await db.owner.query(
      `insert into payment_events(id, tenant_id, student_id, invoice_id, month, kind, amount, method, client_ts, effective_ts, actor_id)
       values ($1, $2, $3, $4, '2026-11', 'payment', 100, 'cash', now(), now(), $5)`,
      [pay, t, s1, inv, u],
    );
    const restore = (invoice: string, month: string, method: string, of: string | null) =>
      db.owner.query(
        `insert into payment_events(id, tenant_id, student_id, invoice_id, month, kind, amount, method, restores_event_id, client_ts, effective_ts, actor_id)
         values ($1, $2, $3, $4, $5, 'payment', 100, $6, $7, now(), now(), $8)`,
        [randomUUID(), t, s1, invoice, month, method, of, u],
      );
    await expect(restore(other, '2026-12', 'restore', pay)).rejects.toMatchObject({ code: '23503' });
    await expect(restore(inv, '2026-11', 'restore', randomUUID())).rejects.toMatchObject({ code: '23503' });
    await expect(restore(inv, '2026-11', 'restore', null)).rejects.toMatchObject({ code: '23514' });
    await expect(restore(inv, '2026-11', 'cash', pay)).rejects.toMatchObject({ code: '23514' });
    await restore(inv, '2026-11', 'restore', pay);
    await expect(restore(inv, '2026-11', 'restore', pay)).rejects.toMatchObject({ code: '23505' });
  });

  it('a money conflict bound to an invoice must name that invoice\'s student (23503)', async () => {
    const { t, s1, s2, inv } = await seed();
    const conflict = (student: string, invoice: string | null) =>
      db.owner.query("insert into money_conflicts(id, tenant_id, student_id, invoice_id, kind, amount) values ($1, $2, $3, $4, 'voided_payment', 10)", [
        randomUUID(), t, student, invoice,
      ]);
    await expect(conflict(s2, inv)).rejects.toMatchObject({ code: '23503' });
    await conflict(s1, inv);
    await conflict(s2, null);
  });

  it('a conflict bound to a payment event must name that event\'s student (23503)', async () => {
    const { t, u, s1, s2, inv } = await seed();
    const ev = randomUUID();
    await db.owner.query(
      `insert into payment_events(id, tenant_id, student_id, invoice_id, month, kind, amount, client_ts, effective_ts, actor_id)
       values ($1, $2, $3, $4, '2026-11', 'payment', 50, now(), now(), $5)`,
      [ev, t, s1, inv, u],
    );
    const conflict = (student: string) =>
      db.owner.query("insert into money_conflicts(id, tenant_id, student_id, kind, amount, payment_event_id) values ($1, $2, $3, 'voided_payment', 50, $4)", [
        randomUUID(), t, student, ev,
      ]);
    await expect(conflict(s2)).rejects.toMatchObject({ code: '23503' });
    await conflict(s1);
  });

  it('an invoice is cancelled iff it has cancelled_at (23514)', async () => {
    const { inv } = await seed();
    await expect(db.owner.query("update invoices set status = 'cancelled' where id = $1", [inv])).rejects.toMatchObject({ code: '23514' });
    await expect(db.owner.query("update invoices set cancelled_at = now(), cancel_reason = 'manual' where id = $1", [inv])).rejects.toMatchObject({
      code: '23514',
    });
    await db.owner.query("update invoices set status = 'cancelled', cancelled_at = now(), cancel_reason = 'manual' where id = $1", [inv]);
  });

  it('the invoices touch trigger ignores the generated net column (touch_updated_at_ignoring)', async () => {
    const { rows } = await db.owner.query(`
      select p.proname, encode(t.tgargs, 'escape') as args
        from pg_trigger t join pg_proc p on p.oid = t.tgfoid
       where t.tgrelid = 'public.invoices'::regclass and t.tgname = 'sync_touch_updated_at'`);
    expect(rows).toEqual([{ proname: 'touch_updated_at_ignoring', args: 'net\\000' }]);
  });
});
