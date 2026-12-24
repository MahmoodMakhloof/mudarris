import { Injectable } from '@nestjs/common';
import { sql, Transaction } from 'kysely';
import { newId } from '../common/ids';
import type { DB } from '../db/schema';
import type { Rendered, TeacherVoice } from './copy';
import { CAN_WAIT, FAMILY_KINDS, STAFF_KIND_PERMISSION, STAFF_KINDS } from './kinds';

export type FamilyEnqueue = {
  recipient: 'family';
  kind: (typeof FAMILY_KINDS)[number];
  studentId: string;
  audience: 'parent' | 'student' | 'both';
  rendered: Rendered;
  data?: Record<string, string>;
  dedupeKey: string;
};
/** The quiet-hours part of `voice()`; pass it to `enqueue` to skip a second profile read. */
export type QuietProfile = { timezone: string; quietStart: number | null; quietEnd: number | null };
export type TeacherProfileVoice = TeacherVoice & QuietProfile;

export type StaffEnqueue = {
  recipient: 'staff';
  kind: (typeof STAFF_KINDS)[number];
  rendered: Rendered;
  data?: Record<string, string>;
  dedupeKey: string;
};

/**
 * The notification outbox. `enqueue` runs inside the caller's tenant transaction, so a notification
 * (and its push deliveries) exists only if the change that caused it commits.
 */
@Injectable()
export class NotificationService {
  /** Writes the notification and its deliveries in `trx` (caller's tenant context). Returns null on a dedupe hit (nothing written). */
  async enqueue(
    trx: Transaction<DB>,
    tenantId: string,
    n: FamilyEnqueue | StaffEnqueue,
    now: Date,
    /** The tenant's `voice()` when the caller already read it (quiet hours come from it, no second read). */
    profile?: QuietProfile,
  ): Promise<{ id: string; deliveries: number } | null> {
    // Money is parent-only. A violation is a programming bug (never a stored rejection); the DB CHECK is the backstop.
    if (n.rendered.containsMoney && (n.recipient !== 'family' || n.audience !== 'parent')) {
      throw new Error(`notification ${n.kind} contains money but is not parent-only`);
    }
    const family = n.recipient === 'family';
    const inserted = await trx
      .insertInto('notifications')
      .values({
        id: newId(),
        tenant_id: tenantId,
        recipient: n.recipient,
        student_id: family ? n.studentId : null,
        audience: family ? n.audience : null,
        permission: family ? null : STAFF_KIND_PERMISSION[n.kind],
        kind: n.kind,
        title: n.rendered.title,
        body: n.rendered.body,
        data: JSON.stringify(n.data ?? {}),
        contains_money: n.rendered.containsMoney,
        dedupe_key: n.dedupeKey,
        created_at: now,
      })
      .onConflict((oc) => oc.columns(['tenant_id', 'dedupe_key']).doNothing())
      .returning('id')
      .executeTakeFirst();
    if (!inserted) return null;

    const devices = family ? await this.familyDevices(trx, tenantId, n) : await this.staffDevices(trx, tenantId, n);
    if (devices.length === 0) return { id: inserted.id, deliveries: 0 };

    const release = await this.releaseAt(trx, tenantId, now, profile);
    const target = family ? 'family_device' : 'staff_device';
    const rows = await trx
      .insertInto('notification_deliveries')
      .values(
        devices.map((d) => ({
          id: newId(),
          tenant_id: tenantId,
          notification_id: inserted.id,
          target,
          device_id: d.id,
          status: 'pending' as const,
          next_attempt_at: release,
          can_wait: CAN_WAIT.includes(n.kind),
          created_at: now,
        })),
      )
      .onConflict((oc) => oc.columns(['notification_id', 'target', 'device_id']).doNothing())
      .returning('id')
      .execute();
    return { id: inserted.id, deliveries: rows.length };
  }

  /** Teacher voice (honorific, gender, display name, timezone, quiet hours) for templates; one query. */
  async voice(trx: Transaction<DB>): Promise<TeacherProfileVoice> {
    // RLS scopes teacher_profiles to the caller's tenant: exactly one row.
    const p = await trx
      .selectFrom('teacher_profiles')
      .select(['honorific', 'gender', 'display_name', 'timezone', 'quiet_hours_start', 'quiet_hours_end'])
      .executeTakeFirstOrThrow();
    return {
      honorific: p.honorific,
      gender: p.gender,
      displayName: p.display_name,
      timezone: p.timezone,
      quietStart: p.quiet_hours_start,
      quietEnd: p.quiet_hours_end,
    };
  }

  /** Tokened, unrevoked devices on the student's active codes that match the audience and have not muted the kind. */
  private familyDevices(trx: Transaction<DB>, tenantId: string, n: FamilyEnqueue): Promise<{ id: string }[]> {
    let q = trx
      .selectFrom('family_devices as d')
      .innerJoin('access_codes as c', (j) => j.onRef('c.tenant_id', '=', 'd.tenant_id').onRef('c.id', '=', 'd.access_code_id'))
      .select('d.id')
      .where('d.tenant_id', '=', tenantId)
      .where('c.student_id', '=', n.studentId)
      .where('c.active', '=', true)
      .where('d.revoked_at', 'is', null)
      .where('d.push_token', 'is not', null)
      .where(sql<boolean>`not (${n.kind} = any(d.muted_kinds))`);
    if (n.audience !== 'both') q = q.where('c.scope', '=', n.audience);
    return q.orderBy('d.id').execute();
  }

  /** Devices of active members who may see the kind (owner sees every staff kind). */
  private staffDevices(trx: Transaction<DB>, tenantId: string, n: StaffEnqueue): Promise<{ id: string }[]> {
    const permission = STAFF_KIND_PERMISSION[n.kind];
    return trx
      .selectFrom('staff_devices as sd')
      .innerJoin('memberships as m', (j) => j.onRef('m.tenant_id', '=', 'sd.tenant_id').onRef('m.user_id', '=', 'sd.user_id'))
      .select('sd.id')
      .where('sd.tenant_id', '=', tenantId)
      .where('m.status', '=', 'active')
      .where((eb) => eb.or([eb('m.role', '=', 'owner'), sql<boolean>`${permission} = any(m.permissions)`]))
      .orderBy('sd.id')
      .execute();
  }

  /** `now`, or the next local quiet_hours_end:00 when `now` falls in the tenant's quiet window. */
  private async releaseAt(trx: Transaction<DB>, tenantId: string, now: Date, profile?: QuietProfile): Promise<Date> {
    const p = profile
      ? { timezone: profile.timezone, quiet_hours_start: profile.quietStart, quiet_hours_end: profile.quietEnd }
      : await trx
          .selectFrom('teacher_profiles')
          .select(['timezone', 'quiet_hours_start', 'quiet_hours_end'])
          .where('tenant_id', '=', tenantId)
          .executeTakeFirst();
    if (!p || p.quiet_hours_start === null || p.quiet_hours_end === null) return now;
    // quiet_hours_release returns NULL for a NULL zone, and next_attempt_at is NOT NULL: never pass one.
    if (!p.timezone) throw new Error('tenant profile has no timezone');
    const { rows } = await sql<{ release: Date }>`
      select quiet_hours_release(${now}::timestamptz, ${p.timezone}::text, ${p.quiet_hours_start}::int, ${p.quiet_hours_end}::int) as release`.execute(trx);
    return rows[0].release;
  }
}
