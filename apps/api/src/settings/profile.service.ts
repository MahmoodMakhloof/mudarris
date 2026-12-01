import { Inject, Injectable } from '@nestjs/common';
import { Kysely, Selectable, Transaction } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import type { DB, TeacherLinksTable, TeacherProfilesTable } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';

export const RESERVED_SLUGS = [
  'admin', 'api', 'app', 'www', 'login', 'signup', 'pricing', 'register', 'help', 'support', 'static', 'assets', '_next', 'mudarris',
];

/** The columns SELECT_PROFILE reads (the feed view). */
type ProfileRow = Pick<Selectable<TeacherProfilesTable>, (typeof SELECT_PROFILE)[number]>;
type LinkRow = Selectable<TeacherLinksTable>;

/** The profile as the change feed carries it (id = tenant id); GET /profile adds slug and links. */
export function profileView(r: ProfileRow) {
  return {
    displayName: r.display_name,
    honorific: r.honorific,
    gender: r.gender,
    subjects: r.subjects,
    gradesTaught: r.grades_taught,
    timezone: r.timezone,
    currency: r.currency,
    contactPhone: r.contact_phone,
    slogan: r.slogan,
    bio: r.bio,
    registrationOpen: r.registration_open,
    dailySummaryEnabled: r.daily_summary_enabled,
    dailySummaryHour: r.daily_summary_hour,
    quietHoursStart: r.quiet_hours_start,
    quietHoursEnd: r.quiet_hours_end,
    billing: {
      mode: r.billing_mode,
      billDay: r.bill_day,
      halfMonthThreshold: r.half_month_threshold,
      graceDays: r.grace_days,
      siblingDiscountPercent: r.sibling_discount_percent,
      exemptionReasons: r.exemption_reasons,
    },
  };
}

export const linkView = (r: Pick<LinkRow, 'id' | 'platform' | 'url' | 'sort_order'>) => ({
  id: r.id,
  platform: r.platform,
  url: r.url,
  sortOrder: r.sort_order,
});

export const BILLING_FIELDS = {
  billingMode: 'billing_mode',
  billDay: 'bill_day',
  halfMonthThreshold: 'half_month_threshold',
  graceDays: 'grace_days',
  siblingDiscountPercent: 'sibling_discount_percent',
  exemptionReasons: 'exemption_reasons',
} as const;

const SELECT_PROFILE = [
  'tenant_id', 'display_name', 'honorific', 'gender', 'subjects', 'grades_taught', 'timezone', 'currency', 'contact_phone',
  'slogan', 'bio', 'registration_open', 'billing_mode', 'bill_day', 'half_month_threshold', 'grace_days',
  'sibling_discount_percent', 'exemption_reasons', 'daily_summary_enabled', 'daily_summary_hour', 'quiet_hours_start',
  'quiet_hours_end', 'updated_at',
] as const;

@Injectable()
export class ProfileService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly audit: AuditService,
  ) {}

  async get(tenantId: string) {
    return withTenant(this.db, tenantId, async (trx) => {
      const p = await trx.selectFrom('teacher_profiles').select(SELECT_PROFILE).where('tenant_id', '=', tenantId).executeTakeFirst();
      if (!p) throw apiError(404, 'not_found', 'Profile not found');
      const t = await trx.selectFrom('tenants').select('slug').where('id', '=', tenantId).executeTakeFirstOrThrow();
      const links = await trx
        .selectFrom('teacher_links')
        .select(['id', 'platform', 'url', 'sort_order'])
        .orderBy('sort_order')
        .orderBy('platform')
        .execute();
      return { ...profileView(p), slug: t.slug, links: links.map(linkView) };
    });
  }

  async loadProfiles(trx: Transaction<DB>, ids: string[]): Promise<Map<string, object>> {
    const rows = await trx.selectFrom('teacher_profiles').select(SELECT_PROFILE).where('tenant_id', 'in', ids).execute();
    return new Map(rows.map((r) => [r.tenant_id, { id: r.tenant_id, ...profileView(r) }]));
  }

  async loadLinks(trx: Transaction<DB>, ids: string[]): Promise<Map<string, object>> {
    const rows = await trx.selectFrom('teacher_links').select(['id', 'platform', 'url', 'sort_order']).where('id', 'in', ids).execute();
    return new Map(rows.map((r) => [r.id, linkView(r)]));
  }

  /** Sets the slug (own transaction: tenants is not a synced table). Taken -> 409 slug_taken. */
  async setSlug(actor: { tid: string; sub: string }, slug: string): Promise<{ slug: string }> {
    return withTenant(this.db, actor.tid, async (trx) => {
      const before = await trx.selectFrom('tenants').select('slug').where('id', '=', actor.tid).executeTakeFirstOrThrow();
      try {
        // Savepoint-free: a unique violation aborts the tx, which we abandon by throwing.
        await trx.updateTable('tenants').set({ slug }).where('id', '=', actor.tid).execute();
      } catch (e) {
        if ((e as { code?: string })?.code === '23505') throw apiError(409, 'slug_taken', 'This address is already taken');
        throw e;
      }
      await this.audit.record(trx, {
        tenantId: actor.tid,
        actorType: 'staff',
        actorId: actor.sub,
        action: 'settings.slug_changed',
        entity: 'tenant',
        entityId: actor.tid,
        data: { before: before.slug, after: slug },
      });
      return { slug };
    });
  }
}
