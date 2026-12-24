import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import { z } from 'zod';
import { AuditService } from '../audit/audit.service';
import { BILLING_STORE, type BillingStore } from '../billing/billing.store';
import { CHECKLIST_KEYS, checklistReached } from '../billing/onboarding.service';
import { SubscriptionService } from '../billing/subscription.service';
import { apiError } from '../common/api-error';
import { canonicalEgyptPhone } from '../common/egypt';
import { UUID_RE } from '../common/uuid';
import { parseBody } from '../common/validate';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withPlatform } from '../tenancy/with-platform';
import { withTenant } from '../tenancy/with-tenant';

export const TENANT_STATUSES = ['trial', 'active', 'past_due', 'suspended', 'cancelled'] as const;
export type TenantStatus = (typeof TENANT_STATUSES)[number];
/** GET /admin/tenants page size. */
export const ADMIN_TENANTS_PAGE_SIZE = 25;
export const ADMIN_AUDIT_DEFAULT_LIMIT = 50;
export const ADMIN_AUDIT_MAX_LIMIT = 100;

const ISO_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}:\d{2})$/;
const validIso = (s: string) => ISO_RE.test(s) && !Number.isNaN(Date.parse(s));

export const listQuerySchema = z
  .object({
    q: z.string().trim().max(200).optional(),
    status: z.enum(TENANT_STATUSES).optional(),
    page: z.string().regex(/^[1-9]\d{0,5}$/, 'must be a positive integer').optional(),
  })
  .strict();

/**
 * `before` is the opaque `nextBefore` of the previous page (`<ISO µs>~<uuid>`), or a plain ISO timestamp.
 * The id half breaks ties: rows written in one transaction share `at` (now()), so a time-only cursor would skip them.
 */
export const auditQuerySchema = z
  .object({
    before: z
      .string()
      .max(80)
      .refine((s) => {
        const [at, id, ...rest] = s.split('~');
        return rest.length === 0 && validIso(at) && (id === undefined || UUID_RE.test(id));
      }, 'must be an ISO timestamp or a nextBefore cursor')
      .optional(),
    limit: z.string().regex(/^\d{1,3}$/, 'must be an integer').optional(),
  })
  .strict();

export const statusBodySchema = z
  .object({
    // trial / past_due belong to billing (Phase 6); the admin only suspends and restores.
    status: z.enum(['active', 'suspended']),
    reason: z.string().trim().min(3).max(500),
  })
  .strict();

/** How long a teacher counts as new. */
export const NEWCOMER_DAYS = 30;

interface NewcomerRow {
  id: string;
  display_name: string;
  honorific: string | null;
  owner_email: string | null;
  owner_phone: string | null;
  created_at: Date;
  last_activity_at: Date | null;
  contacted_at: Date | null;
  milestones: string[];
}
interface OwnerRow {
  email: string;
  phone: string | null;
  honorific: string | null;
  contacted_at: Date | null;
}
interface TenantRow {
  id: string;
  slug: string | null;
  display_name: string;
  status: TenantStatus;
  created_at: Date;
  owner_email: string | null;
  staff_count: number;
  active_students: number;
  last_activity_at: Date | null;
  total_count: string;
}
interface TenantDetailRow extends TenantRow {
  groups_active: number;
  students_total: number;
  family_devices: number;
  pending_registrations: number;
  staff: { email: string; role: string; status: string }[];
}

const iso = (d: Date | string | null) => (d === null ? null : new Date(d).toISOString());

const tenantView = (r: TenantRow) => ({
  id: r.id,
  slug: r.slug,
  displayName: r.display_name,
  status: r.status,
  createdAt: iso(r.created_at),
  ownerEmail: r.owner_email,
  staffCount: r.staff_count,
  activeStudents: r.active_students,
  lastActivityAt: iso(r.last_activity_at),
});

/** Audit data keys that could hold a credential. Nothing writes such keys today; this is defence in depth. It also hides exam answer keys (correctOptions, acceptedAnswers) at any depth. */
const SECRET_KEY_RE = /password|secret|token|otp|hash|hmac|cookie|authorization|correctOptions|acceptedAnswers/i;
export function redactSecrets(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(redactSecrets);
  if (v && typeof v === 'object') {
    return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, SECRET_KEY_RE.test(k) ? '[redacted]' : redactSecrets(x)]));
  }
  return v;
}

const notFound = () => apiError(404, 'not_found', 'Tenant not found');

/**
 * Platform admin reads and the suspend/restore switch. Cross-tenant reads go only through the owner-owned
 * SECURITY DEFINER functions of migrations 0036 and 0053 (aggregates, no student PII, no money); per-tenant reads and
 * the status write run inside withTenant(id), so the app role's RLS is never widened.
 */
@Injectable()
export class AdminTenantsService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly audit: AuditService,
    @Inject(BILLING_STORE) private readonly store: BillingStore,
    private readonly subs: SubscriptionService,
  ) {}

  async stats() {
    const { rows } = await sql<{
      tenants_by_status: Record<TenantStatus, number>;
      signups_7d: number;
      signups_30d: number;
      active_students_total: number;
    }>`select * from admin_platform_stats()`.execute(this.db);
    const r = rows[0];
    return {
      tenantsByStatus: r.tenants_by_status,
      signups7d: r.signups_7d,
      signups30d: r.signups_30d,
      activeStudentsTotal: r.active_students_total,
    };
  }

  /** Who asked first is first (0044). */
  async erasures() {
    const { rows } = await withPlatform(this.db, (trx) =>
      sql<{ id: string; display_name: string; owner_email: string | null; requested_at: Date }>`
        select t.id, t.display_name, t.owner_email, e.requested_at
        from erasures e cross join lateral admin_tenant_detail(e.owner_tenant_id) t
        where e.student_id is null and e.erased_at is null
        order by e.requested_at, e.id`.execute(trx),
    );
    return { items: rows.map((r) => ({ tenantId: r.id, displayName: r.display_name, ownerEmail: r.owner_email, requestedAt: iso(r.requested_at) })) };
  }

  /**
   * The teachers of the last `NEWCOMER_DAYS` who did not finish the first steps, newest first: who to call, on which number, and
   * where he stopped.
   */
  async newcomers() {
    const { rows } = await sql<NewcomerRow>`select * from admin_newcomers(${NEWCOMER_DAYS})`.execute(this.db);
    const items = rows
      .map((r) => ({
        id: r.id,
        displayName: r.display_name,
        honorific: r.honorific,
        ownerEmail: r.owner_email,
        ownerPhone: r.owner_phone,
        createdAt: iso(r.created_at),
        lastActivityAt: iso(r.last_activity_at),
        contactedAt: iso(r.contacted_at),
        reached: checklistReached(r.milestones),
      }))
      .filter((x) => x.reached.length < CHECKLIST_KEYS.length);
    return { steps: CHECKLIST_KEYS, items };
  }

  async list(query: unknown) {
    const q = parseBody(listQuerySchema, query);
    const page = q.page ? Number(q.page) : 1;
    // A number is stored one way, however the admin pastes it (+20 101 234 5678).
    const text = canonicalEgyptPhone(q.q ?? '') ?? q.q ?? '';
    const status = q.status ?? null;
    const call = (limit: number, offset: number) =>
      sql<TenantRow>`select * from admin_list_tenants(${text}, ${status}, ${limit}, ${offset})`.execute(this.db);
    const { rows } = await call(ADMIN_TENANTS_PAGE_SIZE, (page - 1) * ADMIN_TENANTS_PAGE_SIZE);
    let total = rows.length ? Number(rows[0].total_count) : 0;
    // Past the last page the window count has no row to ride on; ask for the first row only.
    if (!rows.length && page > 1) {
      const first = await call(1, 0);
      total = first.rows.length ? Number(first.rows[0].total_count) : 0;
    }
    return { items: rows.map(tenantView), total, page };
  }

  async detail(id: string) {
    const { rows } = await sql<TenantDetailRow>`select * from admin_tenant_detail(${id})`.execute(this.db);
    const r = rows[0];
    if (!r) throw notFound();
    const owner = (await sql<OwnerRow>`select * from admin_owner(${id})`.execute(this.db)).rows[0];
    const milestones = await withTenant(this.db, id, (trx) => trx.selectFrom('onboarding_milestones').select('key').where('tenant_id', '=', id).execute());
    return {
      ...tenantView(r),
      honorific: owner?.honorific ?? null,
      ownerPhone: owner?.phone ?? null,
      contactedAt: iso(owner?.contacted_at ?? null),
      steps: CHECKLIST_KEYS,
      reached: checklistReached(milestones.map((m) => m.key)),
      groupsActive: r.groups_active,
      studentsTotal: r.students_total,
      familyDevices: r.family_devices,
      pendingRegistrations: r.pending_registrations,
      staff: r.staff,
    };
  }

  /** The admin wrote to the teacher (on WhatsApp or by mail, from his own phone): kept so nobody writes to him twice. */
  async contacted(adminId: string, id: string) {
    await this.assertTenant(id);
    const at = new Date();
    await withTenant(this.db, id, (trx) =>
      this.audit.record(trx, { tenantId: id, actorType: 'admin', actorId: adminId, action: 'admin.teacher_contacted', entity: 'tenant', entityId: id }),
    );
    return { contactedAt: at.toISOString() };
  }

  /** The tenant's audit log, newest first (`at DESC, id DESC`), keyset-paged by `before`. */
  async auditLog(id: string, query: unknown) {
    const q = parseBody(auditQuerySchema, query);
    const limit = q.limit ? Number(q.limit) : ADMIN_AUDIT_DEFAULT_LIMIT;
    if (limit < 1 || limit > ADMIN_AUDIT_MAX_LIMIT) {
      throw apiError(400, 'validation_failed', `limit: must be between 1 and ${ADMIN_AUDIT_MAX_LIMIT}`);
    }
    await this.assertTenant(id);
    const [beforeAt, beforeId] = q.before ? q.before.split('~') : [undefined, undefined];
    const rows = await withTenant(this.db, id, (trx) => {
      let s = trx
        .selectFrom('audit_log')
        .select(['id', 'at', 'actor_type', 'actor_id', 'action', 'entity', 'entity_id', 'data'])
        // Full microsecond precision for the cursor (a JS Date keeps only milliseconds).
        .select(sql<string>`to_char(at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as('cursor_at'))
        .where('tenant_id', '=', id);
      if (beforeAt !== undefined) {
        s = beforeId
          ? s.where(sql<boolean>`(at, id) < (${beforeAt}::timestamptz, ${beforeId.toLowerCase()}::uuid)`)
          : s.where(sql<boolean>`at < ${beforeAt}::timestamptz`);
      }
      return s.orderBy('at', 'desc').orderBy('id', 'desc').limit(limit + 1).execute();
    });
    const page = rows.slice(0, limit);
    const last = page[page.length - 1];
    // Platform admins are few and global: name the one who acted, so the log reads as a person and not a uuid.
    const adminIds = [...new Set(page.filter((r) => r.actor_type === 'admin' && r.actor_id).map((r) => r.actor_id!))];
    const admins = adminIds.length ? await this.db.selectFrom('platform_admins').select(['id', 'email']).where('id', 'in', adminIds).execute() : [];
    const adminEmail = new Map(admins.map((a) => [a.id, a.email]));
    return {
      items: page.map((r) => ({
        id: r.id,
        createdAt: iso(r.at as Date),
        actorType: r.actor_type,
        actorId: r.actor_id,
        actorEmail: (r.actor_type === 'admin' && r.actor_id && adminEmail.get(r.actor_id)) || null,
        action: r.action,
        entity: r.entity,
        entityId: r.entity_id,
        data: redactSecrets(r.data ?? {}),
      })),
      nextBefore: rows.length > limit && last ? `${last.cursor_at}~${last.id}` : null,
    };
  }

  /**
   * Suspend (read-only, data kept; closes registration and the public form) or lift a suspension.
   *
   * Goes through SubscriptionService, the single writer of `tenants.status`, the subscription row and the synced
   * billing summary. A plain `tenants.status` update left the three out of step, and lifting a suspension made
   * every tenant `active` whatever its subscription was. `status: 'active'` therefore means "lift the
   * suspension": the tenant goes back to `active` while paid time remains, to `trial` while the trial runs, and
   * otherwise into a fresh `past_due` grace period. The response carries the status it ended up in.
   * The audit row is written in the same transaction (store.forTenant: platform bypass plus the tenant context).
   */
  async setStatus(adminId: string, id: string, body: unknown) {
    const b = parseBody(statusBodySchema, body);
    await this.assertTenant(id);
    return this.store.forTenant(id, async (trx) => {
      const before = await this.subs.getForTenant(trx, id);
      const suspend = b.status === 'suspended';
      if (suspend ? before.status === 'suspended' : before.status !== 'suspended') {
        throw apiError(409, 'no_change', suspend ? 'Tenant is already suspended' : 'Tenant is not suspended');
      }
      const after = suspend ? await this.subs.suspend(trx, id, 'admin') : await this.subs.restore(trx, id);
      // A cancelled subscription is not suspended on top (SubscriptionService.suspend leaves it alone).
      if (after.status === before.status) throw apiError(409, 'no_change', `Tenant stays ${after.status}`);
      await this.audit.record(trx, {
        tenantId: id,
        actorType: 'admin',
        actorId: adminId,
        action: 'admin.tenant_status_changed',
        entity: 'tenant',
        entityId: id,
        data: { before: before.status, after: after.status, reason: b.reason },
      });
      return { id, status: after.status };
    });
  }

  private async assertTenant(id: string) {
    const t = await this.db.selectFrom('tenants').select('id').where('id', '=', id).executeTakeFirst();
    if (!t) throw notFound();
  }
}
