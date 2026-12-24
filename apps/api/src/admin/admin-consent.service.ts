import { Inject, Injectable } from '@nestjs/common';
import { sql, type Transaction } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { BILLING_STORE, type BillingStore } from '../billing/billing.store';
import { apiError } from '../common/api-error';
import type { DB } from '../db/schema';
import { mustHaveReason } from './admin.service';

const HISTORY = 20;

/** One line of «آخر التغييرات». */
export interface ConsentChange {
  at: string;
  action: string;
  /** The admin's e-mail; null for the shared API token, which names nobody. */
  by: string | null;
  reason: string;
  version: number | null;
  asked: boolean | null;
}

/**
 * The consent page (/admin/consent): the only writer of `consent_texts` and `consent_settings` (0043). A text somebody may
 * have agreed to is never edited: a change is a new version, and the admin says whether it asks everybody again (the use of
 * the data changed) or only new guardians read it (a corrected word). Every change is one transaction with its audit row.
 */
@Injectable()
export class AdminConsentService {
  constructor(
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    private readonly audit: AuditService,
  ) {}

  show() {
    return this.store.platform((trx) => this.view(trx));
  }

  addText(text: string, askAgain: boolean, why: string, actorId: string | null) {
    const reason = mustHaveReason(why);
    return this.store.platform(async (trx) => {
      await this.lock(trx);
      const before = await this.settings(trx);
      if (before.body === text) throw apiError(409, 'no_change', 'This is the current text');
      const version = Number((await sql<{ n: number }>`select max(version) + 1 as n from consent_texts`.execute(trx)).rows[0].n);
      await trx.insertInto('consent_texts').values({ version, body: text }).execute();
      await trx
        .updateTable('consent_settings')
        .set({ version, updated_at: new Date(), ...(askAgain ? { accepted_from: version } : {}) })
        .execute();
      await this.audit.record(trx, { tenantId: null, actorType: 'admin', actorId, action: 'admin.consent_text_added', entity: 'consent', data: { reason, version, askAgain } });
      return this.view(trx);
    });
  }

  setAsked(asked: boolean, why: string, actorId: string | null) {
    const reason = mustHaveReason(why);
    return this.store.platform(async (trx) => {
      await this.lock(trx);
      const before = await this.settings(trx);
      if (before.asked === asked) throw apiError(409, 'no_change', asked ? 'Guardians are asked already' : 'Guardians are not asked already');
      await trx.updateTable('consent_settings').set({ asked, updated_at: new Date() }).execute();
      await this.audit.record(trx, { tenantId: null, actorType: 'admin', actorId, action: 'admin.consent_switched', entity: 'consent', data: { reason, asked, version: before.version } });
      return this.view(trx);
    });
  }

  private async view(trx: Transaction<DB>) {
    const s = await this.settings(trx);
    const texts = await trx.selectFrom('consent_texts').selectAll().orderBy('version', 'desc').execute();
    return {
      asked: s.asked,
      version: s.version,
      acceptedFrom: s.accepted_from,
      text: s.body,
      texts: texts.map((t) => ({ version: t.version, text: t.body, createdAt: new Date(t.created_at as unknown as Date).toISOString() })),
      history: await this.history(trx),
    };
  }

  private settings(trx: Transaction<DB>) {
    return trx
      .selectFrom('consent_settings as s')
      .innerJoin('consent_texts as t', 't.version', 's.version')
      .select(['s.asked', 's.version', 's.accepted_from', 't.body'])
      .executeTakeFirstOrThrow();
  }

  /** Two admins at once: the second one waits, and then changes what the first one left. */
  private async lock(trx: Transaction<DB>): Promise<void> {
    await trx.selectFrom('consent_settings').select('id').forUpdate().execute();
  }

  private async history(trx: Transaction<DB>): Promise<ConsentChange[]> {
    const rows = await trx
      .selectFrom('audit_log')
      .leftJoin('platform_admins', 'platform_admins.id', 'audit_log.actor_id')
      .select(['audit_log.at', 'audit_log.action', 'audit_log.data', 'platform_admins.email'])
      .where('audit_log.tenant_id', 'is', null)
      .where('audit_log.entity', '=', 'consent')
      .orderBy('audit_log.at', 'desc')
      .limit(HISTORY)
      .execute();
    return rows.map((r) => {
      const d = r.data as { reason?: string; version?: number; asked?: boolean };
      return {
        at: new Date(r.at as unknown as Date).toISOString(),
        action: r.action,
        by: r.email ?? null,
        reason: d.reason ?? '',
        version: d.version ?? null,
        asked: d.asked ?? null,
      };
    });
  }
}
