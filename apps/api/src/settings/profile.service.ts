import { Inject, Injectable } from '@nestjs/common';
import { Kysely, Selectable, sql, Transaction } from 'kysely';
import { z } from 'zod';
import { AuditService } from '../audit/audit.service';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import type { DB, TeacherLinksTable, TeacherProfilesTable } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import RESERVED from './reserved-slugs.json';

/** Words no tenant may use as a slug: top-level routes of mudarris.online and brand words. Shared with apps/web tests. */
export const RESERVED_SLUGS: readonly string[] = RESERVED;
/** 3-32 lowercase letters, digits or hyphens, not starting or ending with a hyphen. */
export const SLUG_RE = /^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$/;
/** The slug field rule shared by PUT /profile/slug and POST /auth/signup: format, then the reserved list. */
export const slugRule = z
  .string()
  .regex(SLUG_RE, 'must be 3-32 lowercase letters, digits or hyphens, not starting or ending with a hyphen')
  .refine((s) => !RESERVED_SLUGS.includes(s), 'this address is reserved');
/** Days an old slug stays reserved for its previous owner after a rename. */
export const SLUG_HOLD_DAYS = 90;
/** Old slugs one tenant may hold at the same time; a further rename waits until a hold expires. */
export const MAX_HELD_SLUGS = 3;

/** SQL: true while a history row's hold is live. */
const holdLive = sql<boolean>`changed_at > now() - make_interval(days => ${SLUG_HOLD_DAYS})`;

export type SlugUnavailableReason = 'invalid' | 'reserved' | 'taken';

/**
 * Sets `slug` as tenantId's slug inside trx, keeping tenant_slug_history in step. Throws 409
 * slug_taken when another tenant uses it or holds it (renamed away less than SLUG_HOLD_DAYS ago).
 * The caller has validated the format and the reserved list. Returns the previous slug.
 *
 * The tenants update runs first: a concurrent rename away from `slug` holds the unique index
 * until it commits, so the history check below (a fresh READ COMMITTED snapshot) sees its row.
 *
 * Caller contract:
 * - trx must run at READ COMMITTED (the default; never REPEATABLE READ or SERIALIZABLE), or the
 *   history check reads a stale snapshot and a concurrent rename's hold can be missed.
 * - On throw, let the error propagate out of the transaction callback so the whole trx aborts.
 *   Never catch-and-continue: the throw can follow a unique violation (the trx is already
 *   aborted) or a history DELETE that must be rolled back so another tenant's hold survives.
 */
export async function claimSlug(trx: Transaction<DB>, tenantId: string, slug: string): Promise<{ before: string | null }> {
  const { slug: before } = await trx.selectFrom('tenants').select('slug').where('id', '=', tenantId).forUpdate().executeTakeFirstOrThrow();
  if (before === slug) return { before };
  // Every rename away from an address holds it for SLUG_HOLD_DAYS. Without a cap one account could park any
  // number of addresses by renaming in a loop. Taking back one of its own held addresses frees a hold, so that
  // is always allowed. (Signup has no previous slug and never reaches this.)
  if (before !== null) {
    const holds = await trx.selectFrom('tenant_slug_history').select('old_slug').where('owner_tenant_id', '=', tenantId).where(holdLive).execute();
    if (holds.length >= MAX_HELD_SLUGS && !holds.some((h) => h.old_slug === slug)) {
      throw apiError(409, 'slug_change_limit', `At most ${MAX_HELD_SLUGS} previous addresses can be held at a time`);
    }
  }
  try {
    // Savepoint-free: a unique violation aborts the tx, which we abandon by throwing.
    await trx.updateTable('tenants').set({ slug }).where('id', '=', tenantId).execute();
  } catch (e) {
    if ((e as { code?: string })?.code === '23505') throw apiError(409, 'slug_taken', 'This address is already taken');
    throw e;
  }
  // Delete-and-inspect (locks the row; the app role has no UPDATE, so no SELECT ... FOR UPDATE).
  // Own old slug reclaimed, or another tenant's expired hold: the delete stands. A live hold of
  // another tenant: throwing rolls the whole transaction back, the row included.
  const held = await trx
    .deleteFrom('tenant_slug_history')
    .where('old_slug', '=', slug)
    .returning(['owner_tenant_id', holdLive.as('live')])
    .executeTakeFirst();
  if (held && held.owner_tenant_id !== tenantId && held.live) throw apiError(409, 'slug_taken', 'This address is already taken');
  if (before !== null) {
    // Upsert without UPDATE (the app role has none on this table): drop any stale row, then insert.
    await trx.deleteFrom('tenant_slug_history').where('old_slug', '=', before).execute();
    await trx.insertInto('tenant_slug_history').values({ old_slug: before, owner_tenant_id: tenantId }).execute();
  }
  return { before };
}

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
    payWallet: r.pay_wallet,
    payInstapay: r.pay_instapay,
    slogan: r.slogan,
    bio: r.bio,
    registrationOpen: r.registration_open,
    accent: r.accent,
    pageShowSchedule: r.page_show_schedule,
    /** First 16 hex of the object's sha256 (the public media URL's `v`), or null when none is set. */
    logoVersion: r.logo_sha256?.slice(0, 16) ?? null,
    coverVersion: r.cover_sha256?.slice(0, 16) ?? null,
    dailySummaryEnabled: r.daily_summary_enabled,
    dailySummaryHour: r.daily_summary_hour,
    quietHoursStart: r.quiet_hours_start,
    quietHoursEnd: r.quiet_hours_end,
    feeReminders: r.fee_reminders,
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
  'pay_wallet', 'pay_instapay',
  'slogan', 'bio', 'registration_open', 'billing_mode', 'bill_day', 'half_month_threshold', 'grace_days',
  'sibling_discount_percent', 'exemption_reasons', 'daily_summary_enabled', 'daily_summary_hour', 'quiet_hours_start',
  'quiet_hours_end', 'fee_reminders', 'accent', 'page_show_schedule', 'logo_sha256', 'cover_sha256', 'updated_at',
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

  /** Whether `slug` could be claimed now (public, unauthenticated). Format first, so uppercase is `invalid`. */
  async slugAvailability(slug: unknown): Promise<{ slug: string; available: boolean; reason: SlugUnavailableReason | null }> {
    const s = typeof slug === 'string' ? slug : '';
    const no = (reason: SlugUnavailableReason) => ({ slug: s, available: false, reason });
    if (!SLUG_RE.test(s)) return no('invalid');
    if (RESERVED_SLUGS.includes(s)) return no('reserved');
    const live = await this.db.selectFrom('tenants').select('id').where('slug', '=', s).executeTakeFirst();
    if (live) return no('taken');
    const held = await this.db.selectFrom('tenant_slug_history').select('old_slug').where('old_slug', '=', s).where(holdLive).executeTakeFirst();
    if (held) return no('taken');
    return { slug: s, available: true, reason: null };
  }

  /** Sets the slug (own transaction: tenants is not a synced table). Taken or held -> 409 slug_taken. */
  async setSlug(actor: { tid: string; sub: string }, slug: string): Promise<{ slug: string }> {
    return withTenant(this.db, actor.tid, async (trx) => {
      const { before } = await claimSlug(trx, actor.tid, slug);
      await this.audit.record(trx, {
        tenantId: actor.tid,
        actorType: 'staff',
        actorId: actor.sub,
        action: 'settings.slug_changed',
        entity: 'tenant',
        entityId: actor.tid,
        data: { before, after: slug },
      });
      return { slug };
    });
  }
}
