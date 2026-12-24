import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql, type ExpressionBuilder, type RawBuilder, type Transaction } from 'kysely';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { zUuid } from '../common/uuid';
import { parseBody } from '../common/validate';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import type { FamilyContext } from '../family/family-auth.guard';
import { withTenant } from '../tenancy/with-tenant';
import { FAMILY_KINDS, PARENT_KINDS } from './kinds';

export type FamilyKind = (typeof FAMILY_KINDS)[number];

/** `?before=<id>&limit=1..50` (default 30); any other key is 400. */
const listQuery = z
  .object({ before: zUuid.optional(), limit: z.coerce.number().int().min(1).max(50).default(30) })
  .strict();
const seenBody = z.object({ upTo: zUuid }).strict();
const pushTokenBody = z.object({ token: z.string().min(1).max(4096) }).strict();
const preferencesBody = z
  .object({ mutedKinds: z.array(z.enum(FAMILY_KINDS)).max(FAMILY_KINDS.length) })
  .strict()
  .refine((b) => new Set(b.mutedKinds).size === b.mutedKinds.length, { message: 'mutedKinds must be unique', path: ['mutedKinds'] });
const staffPushTokenBody = z
  .object({ token: z.string().min(1).max(4096), platform: z.literal('android'), deviceName: z.string().trim().max(100).optional() })
  .strict();
const staffTokenBody = z.object({ token: z.string().min(1).max(4096) }).strict();

export interface InboxItem {
  id: string;
  kind: string;
  title: string;
  body: string;
  data: Record<string, unknown>;
  createdAt: string;
  seen: boolean;
}
export interface InboxPage {
  items: InboxItem[];
  unseen: number;
  next: string | null;
}

type Visible = (eb: ExpressionBuilder<DB, 'notifications'>) => ReturnType<ExpressionBuilder<DB, 'notifications'>['and']>;

/** Kinds a scope may see (and so mute): money never reaches a student scope. */
export function availableKinds(scope: FamilyContext['scope']): FamilyKind[] {
  return FAMILY_KINDS.filter((k) => scope === 'parent' || !PARENT_KINDS.includes(k));
}

/**
 * In-app notification lists, seen marks, push tokens and mute preferences, for family devices and staff.
 * Every read is the visible set only: family = this student and the scope's audiences; staff = owner all,
 * others the kinds whose permission they hold. A foreign or invisible id is indistinguishable from an unknown one.
 */
@Injectable()
export class InboxService {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  // ---------- family ----------

  private familyVisible(f: FamilyContext): Visible {
    const audiences = f.scope === 'parent' ? (['parent', 'both'] as const) : (['student', 'both'] as const);
    return (eb) =>
      eb.and([
        eb('tenant_id', '=', f.tenantId),
        eb('recipient', '=', 'family'),
        eb('student_id', '=', f.studentId),
        eb('audience', 'in', audiences),
        // Belt and braces beyond the audience CHECKs: a student never gets a money row.
        ...(f.scope === 'parent' ? [] : [eb('contains_money', '=', false)]),
      ]);
  }

  familyList(f: FamilyContext, query: unknown): Promise<InboxPage> {
    const q = parseBody(listQuery, query);
    return withTenant(this.db, f.tenantId, (trx) =>
      this.page(trx, this.familyVisible(f), sql<Date | null>`(select notifications_seen_at from family_devices where id = ${f.deviceId})`, q),
    );
  }

  familySeen(f: FamilyContext, body: unknown): Promise<void> {
    const { upTo } = parseBody(seenBody, body);
    return withTenant(this.db, f.tenantId, async (trx) => {
      const row = await this.visibleRow(trx, this.familyVisible(f), upTo);
      if (!row) throw apiError(404, 'not_found', 'Notification not found');
      // Monotonic: greatest() ignores the NULL of a never-seen device, and an older upTo never un-sees.
      await trx
        .updateTable('family_devices')
        .set({ notifications_seen_at: sql<Date>`greatest(notifications_seen_at, (select created_at from notifications where id = ${upTo}))` })
        .where('id', '=', f.deviceId)
        .execute();
    });
  }

  /** Sets this device's FCM token. Never clears it from other devices (several codes on one phone share a token). */
  familySetPushToken(f: FamilyContext, body: unknown): Promise<void> {
    const { token } = parseBody(pushTokenBody, body);
    return this.setDeviceToken(f, token);
  }

  familyClearPushToken(f: FamilyContext): Promise<void> {
    return this.setDeviceToken(f, null);
  }

  familyPreferences(f: FamilyContext) {
    return withTenant(this.db, f.tenantId, async (trx) => {
      const d = await trx.selectFrom('family_devices').select('muted_kinds').where('id', '=', f.deviceId).executeTakeFirstOrThrow();
      return this.preferencesView(f, d.muted_kinds);
    });
  }

  setFamilyPreferences(f: FamilyContext, body: unknown) {
    const { mutedKinds } = parseBody(preferencesBody, body);
    const available = availableKinds(f.scope);
    const bad = mutedKinds.filter((k) => !available.includes(k));
    if (bad.length) throw apiError(400, 'validation_failed', `mutedKinds: not available for this scope: ${bad.join(', ')}`);
    // Stored in FAMILY_KINDS order, so the same set always reads back (and ETags) the same.
    const stored = FAMILY_KINDS.filter((k) => mutedKinds.includes(k));
    return withTenant(this.db, f.tenantId, async (trx) => {
      await trx.updateTable('family_devices').set({ muted_kinds: [...stored] }).where('id', '=', f.deviceId).execute();
      return this.preferencesView(f, stored);
    });
  }

  private preferencesView(f: FamilyContext, muted: readonly string[]) {
    const available = availableKinds(f.scope);
    return { mutedKinds: available.filter((k) => muted.includes(k)), available };
  }

  private setDeviceToken(f: FamilyContext, token: string | null): Promise<void> {
    return withTenant(this.db, f.tenantId, async (trx) => {
      // family_devices is not synced: plain withTenant (no SyncWriter).
      await trx
        .updateTable('family_devices')
        .set({ push_token: token, push_token_updated_at: sql<Date>`now()` })
        .where('id', '=', f.deviceId)
        .execute();
    });
  }

  // ---------- staff ----------

  private staffVisible(user: AccessClaims): Visible {
    return (eb) =>
      eb.and([
        eb('tenant_id', '=', user.tid),
        eb('recipient', '=', 'staff'),
        ...(user.role === 'owner' ? [] : [eb('permission', 'in', user.perms.length ? user.perms : [''])]),
      ]);
  }

  alerts(user: AccessClaims, query: unknown): Promise<InboxPage> {
    const q = parseBody(listQuery, query);
    return withTenant(this.db, user.tid, (trx) =>
      this.page(trx, this.staffVisible(user), sql<Date | null>`(select alerts_seen_at from memberships where user_id = ${user.sub})`, q),
    );
  }

  alertsSeen(user: AccessClaims, body: unknown): Promise<void> {
    const { upTo } = parseBody(seenBody, body);
    return withTenant(this.db, user.tid, async (trx) => {
      const row = await this.visibleRow(trx, this.staffVisible(user), upTo);
      if (!row) throw apiError(404, 'not_found', 'Notification not found');
      await trx
        .updateTable('memberships')
        .set({ alerts_seen_at: sql<Date>`greatest(alerts_seen_at, (select created_at from notifications where id = ${upTo}))` })
        .where('user_id', '=', user.sub)
        .execute();
    });
  }

  /**
   * Upsert on (tenant, token). The caller re-registering its own token is idempotent (same row).
   * I2: a token moving to another staff user (shared phone) is a fresh row with a new id: the old
   * row is deleted first, so the previous user's pending deliveries (keyed by device id) resolve to a
   * NULL token at claim and end as `skipped`, never reaching the new user.
   */
  setStaffPushToken(user: AccessClaims, body: unknown): Promise<void> {
    const b = parseBody(staffPushTokenBody, body);
    const deviceName = b.deviceName ? b.deviceName : null;
    return withTenant(this.db, user.tid, async (trx) => {
      await trx.deleteFrom('staff_devices').where('push_token', '=', b.token).where('user_id', '<>', user.sub).execute();
      await trx
        .insertInto('staff_devices')
        .values({
          id: newId(),
          tenant_id: user.tid,
          user_id: user.sub,
          push_token: b.token,
          platform: b.platform,
          device_name: deviceName,
          created_at: sql<Date>`now()`,
          updated_at: sql<Date>`now()`,
        })
        .onConflict((oc) =>
          oc
            .columns(['tenant_id', 'push_token'])
            .doUpdateSet({ platform: b.platform, device_name: deviceName, updated_at: sql<Date>`now()` })
            // A concurrent register by another user that won the insert keeps its row (never re-pointed).
            .where('staff_devices.user_id', '=', user.sub),
        )
        .execute();
    });
  }

  /** Deletes the caller's own row for the token; an unknown token or another user's row is a silent no-op. */
  deleteStaffPushToken(user: AccessClaims, body: unknown): Promise<void> {
    const { token } = parseBody(staffTokenBody, body);
    return withTenant(this.db, user.tid, async (trx) => {
      await trx.deleteFrom('staff_devices').where('user_id', '=', user.sub).where('push_token', '=', token).execute();
    });
  }

  // ---------- shared ----------

  private visibleRow(trx: Transaction<DB>, visible: Visible, id: string) {
    return trx.selectFrom('notifications').select('id').where(visible).where('id', '=', id).executeTakeFirst();
  }

  /**
   * Newest first (`created_at DESC, id DESC`); `before` must be a visible row. The cursor and the seen mark are
   * compared in SQL, never through a JS Date, so microsecond timestamps never drift by a millisecond.
   */
  private async page(trx: Transaction<DB>, visible: Visible, seenAt: RawBuilder<Date | null>, q: { before?: string; limit: number }): Promise<InboxPage> {
    if (q.before && !(await this.visibleRow(trx, visible, q.before))) throw apiError(400, 'validation_failed', 'before: unknown notification');
    const seen = sql<boolean>`coalesce(created_at <= ${seenAt}, false)`;
    let rows = trx
      .selectFrom('notifications')
      .select(['id', 'kind', 'title', 'body', 'data', 'created_at', seen.as('seen')])
      .where(visible);
    if (q.before) rows = rows.where(sql<boolean>`(created_at, id) < (select n.created_at, n.id from notifications n where n.id = ${q.before})`);
    const list = await rows.orderBy('created_at', 'desc').orderBy('id', 'desc').limit(q.limit + 1).execute();
    const { n } = await trx
      .selectFrom('notifications')
      .select((eb) => eb.fn.countAll<string>().as('n'))
      .where(visible)
      .where(sql<boolean>`not ${seen}`)
      .executeTakeFirstOrThrow();
    const unseen = Number(n);
    const more = list.length > q.limit;
    const items = list.slice(0, q.limit).map((r) => ({
      id: r.id,
      kind: r.kind,
      title: r.title,
      body: r.body,
      data: r.data,
      createdAt: new Date(r.created_at).toISOString(),
      seen: r.seen,
    }));
    return { items, unseen, next: more ? items[items.length - 1].id : null };
  }
}
