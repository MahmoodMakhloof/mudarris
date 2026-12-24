import { Inject, Injectable, Logger } from '@nestjs/common';
import { Kysely, sql, type Transaction } from 'kysely';
import { addMonths, monthOf, tenantTodaySql } from '../common/dates';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { SyncWriter } from '../sync/sync-writer';
import { InvoiceLedger } from './invoice-ledger.service';

export interface InvoiceJobHooks {
  /** Called after each invoice the job creates, with the tenant's running count (test hook: may throw). */
  onInvoice?: (tenantId: string, n: number) => void;
}

export interface InvoiceJobResult {
  tenants: number;
  created: number;
  failed: string[];
}

/**
 * The monthly invoice job. For every tenant (whatever its status) it creates the missing
 * invoices of active students for the previous month and, from the tenant-local bill day on,
 * the current month. "Today" is the tenant's local date at `now` (IANA zone in Postgres, so
 * Egypt's DST is handled).
 *
 * Idempotent and safe to run concurrently (in or across processes): each tenant runs in its
 * own SyncWriter.run transaction, which takes the tenant seq lock first, and the insert is
 * ON CONFLICT DO NOTHING on (tenant, student, month). Existing invoices (cancelled included) are
 * never touched, so a rerun writes nothing (no seq, no audit). A tenant that throws is rolled
 * back as a whole and reported in `failed`; the run moves on.
 *
 * What families paid ahead goes to the new invoices in the same run (V-ADVANCE), so nobody is asked for a month he has paid.
 */
@Injectable()
export class InvoiceJob {
  private readonly logger = new Logger(InvoiceJob.name);

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly writer: SyncWriter,
    private readonly ledger: InvoiceLedger,
  ) {}

  async runOnce(now: Date, hooks: InvoiceJobHooks = {}): Promise<InvoiceJobResult> {
    // `tenants` has no RLS; the app role may read it outside a tenant context.
    const tenants = await this.db.selectFrom('tenants').select('id').orderBy('id').execute();
    let created = 0;
    const failed: string[] = [];
    for (const { id: tenantId } of tenants) {
      try {
        created += await this.runFor(tenantId, now, hooks);
      } catch (err) {
        failed.push(tenantId);
        this.logger.error(`invoice job failed for tenant ${tenantId}: ${(err as Error).message}`, (err as Error).stack);
      }
    }
    return { tenants: tenants.length, created, failed };
  }

  /** One tenant's run: how many invoices it made. */
  async runFor(tenantId: string, now: Date, hooks: InvoiceJobHooks = {}): Promise<number> {
    const { result } = await this.writer.run(tenantId, (trx) => this.runTenant(trx, tenantId, now, hooks));
    return result;
  }

  private async runTenant(trx: Transaction<DB>, tenantId: string, now: Date, hooks: InvoiceJobHooks): Promise<number> {
    const profile = await trx
      .selectFrom('teacher_profiles')
      .select(['timezone', 'bill_day'])
      .where('tenant_id', '=', tenantId)
      .executeTakeFirst();
    if (!profile) return 0;

    const { rows } = await sql<{ today: string }>`
      select to_char(${tenantTodaySql(profile.timezone, now.toISOString())}, 'YYYY-MM-DD') as today`.execute(trx);
    const today = rows[0].today;
    const current = monthOf(today);
    const months = [addMonths(current, -1)];
    if (Number(today.slice(8, 10)) >= profile.bill_day) months.push(current);

    let n = 0;
    for (const month of months) {
      // Join month (or the tenant-local creation date when unset) on or before `month`, and no invoice of it yet: most hours find
      // nobody, and then the run is one query a month and holds the tenant's lock for no longer.
      const students = await trx
        .selectFrom('students as s')
        .select('s.id')
        .where('s.deleted_at', 'is', null)
        .where('s.status', '=', 'active')
        .where(sql<string>`to_char(coalesce(s.join_date, (s.created_at at time zone ${profile.timezone})::date), 'YYYY-MM')`, '<=', month)
        .where((eb) =>
          eb.not(eb.exists(eb.selectFrom('invoices as i').select('i.id').whereRef('i.tenant_id', '=', 's.tenant_id').whereRef('i.student_id', '=', 's.id').where('i.month', '=', month))),
        )
        .orderBy('s.id')
        .execute();
      const created = await this.ledger.ensureMonth(trx, tenantId, students.map((s) => s.id), month);
      for (let i = 0; i < created.length; i++) {
        n++;
        hooks.onInvoice?.(tenantId, n);
      }
    }
    await this.ledger.spendCredit(trx, tenantId, { type: 'system' });
    return n;
  }
}
