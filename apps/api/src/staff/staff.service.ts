import { randomInt } from 'node:crypto';
import { Inject, Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { PlanLimitError, PlanLimitsService } from '../billing/plan-limits.service';
import { AuditService } from '../audit/audit.service';
import { hashPassword } from '../auth/passwords';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { ROLE_PRESETS, StaffRole } from '../permissions/role-presets';
import { withTenant } from '../tenancy/with-tenant';

// No 0/O/1/l/I: the owner reads this out to the new assistant.
const PASSWORD_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
const generatePassword = () => Array.from({ length: 10 }, () => PASSWORD_ALPHABET[randomInt(PASSWORD_ALPHABET.length)]).join('');
/** Non-owners may only hand out / touch access that is a subset of their own (current, DB-read) permissions. */
const assertWithinCaller = (actor: AccessClaims, perms: readonly string[]) => {
  if (actor.role === 'owner') return;
  if (!perms.every((p) => actor.perms.includes(p))) throw apiError(403, 'forbidden', 'You cannot grant or change access beyond your own');
};
const isUniqueViolation = (e: unknown) => (e as { code?: string })?.code === '23505';

export interface PatchInput {
  role?: StaffRole;
  permissions?: Permission[];
  status?: 'active' | 'disabled';
}

@Injectable()
export class StaffService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly audit: AuditService,
    private readonly limits: PlanLimitsService,
  ) {}

  async create(actor: AccessClaims, input: { email: string; displayName: string; role: StaffRole; permissions?: Permission[] }) {
    const id = newId();
    const initialPassword = generatePassword();
    const passwordHash = await hashPassword(initialPassword);
    const permissions = input.permissions ?? ROLE_PRESETS[input.role];
    assertWithinCaller(actor, permissions);
    try {
      await withTenant(this.db, actor.tid, async (trx) => {
        // Every invitable role (assistant|supervisor|cashier) counts against the plan; the owner never is one.
        await this.limits.assertCanCreate(trx, actor.tid, 'assistant').catch((e: unknown) => {
          throw e instanceof PlanLimitError ? e.toHttp() : e;
        });
        await trx
          .insertInto('staff_users')
          .values({ id, email: input.email, password_hash: passwordHash, display_name: input.displayName, must_change_password: true })
          .execute();
        await trx
          .insertInto('memberships')
          .values({ id: newId(), tenant_id: actor.tid, user_id: id, role: input.role, permissions: [...permissions] })
          .execute();
        await this.audit.record(trx, {
          tenantId: actor.tid,
          actorType: 'staff',
          actorId: actor.sub,
          action: 'staff.created',
          entity: 'staff_user',
          entityId: id,
          data: { email: input.email, role: input.role },
        });
      });
    } catch (e) {
      if (isUniqueViolation(e)) throw apiError(409, 'email_taken', 'Email is already registered');
      throw e;
    }
    return { id, email: input.email, initialPassword };
  }

  private query(trx: Kysely<DB>) {
    return trx
      .selectFrom('memberships as m')
      .innerJoin('staff_users as u', 'u.id', 'm.user_id')
      .select(['u.id', 'u.email', 'u.display_name', 'm.role', 'm.permissions', 'm.status']);
  }

  private view(r: { id: string; email: string; display_name: string; role: string; permissions: string[]; status: string }) {
    return { id: r.id, email: r.email, displayName: r.display_name, role: r.role, permissions: r.permissions, status: r.status };
  }

  /** `id` is the staff user id. RLS scopes memberships to the caller's tenant. */
  async list(tenantId: string) {
    const rows = await withTenant(this.db, tenantId, (trx) => this.query(trx).orderBy('u.created_at').orderBy('u.id').execute());
    return rows.map((r) => this.view(r));
  }

  /** The member [actor] is about to change: never the owner, never himself, never somebody who may do more than he may. */
  private async editable(trx: Kysely<DB>, actor: AccessClaims, userId: string) {
    const cur = await this.query(trx).where('m.user_id', '=', userId).forUpdate().executeTakeFirst();
    if (!cur) throw apiError(404, 'not_found', 'Staff member not found');
    if (cur.role === 'owner') throw apiError(403, 'forbidden', 'The owner cannot be edited');
    if (userId === actor.sub) throw apiError(403, 'forbidden', 'You cannot edit your own access');
    assertWithinCaller(actor, cur.permissions);
    return cur;
  }

  /** Signs the member out everywhere. */
  private async signOut(trx: Kysely<DB>, userId: string) {
    await trx.updateTable('refresh_tokens').set({ revoked_at: new Date() }).where('user_id', '=', userId).where('revoked_at', 'is', null).execute();
    await trx.deleteFrom('staff_devices').where('user_id', '=', userId).execute();
  }

  /**
   * A temporary password for a member who forgot his, as at the start: shown once to whoever asked for it, and replaced by
   * his own when he signs in. The old one stops working, on every phone, and so does a link he may have been mailed.
   */
  async newPassword(actor: AccessClaims, userId: string) {
    const initialPassword = generatePassword();
    const passwordHash = await hashPassword(initialPassword);
    return withTenant(this.db, actor.tid, async (trx) => {
      const cur = await this.editable(trx, actor, userId);
      await trx.updateTable('staff_users').set({ password_hash: passwordHash, must_change_password: true }).where('id', '=', userId).execute();
      await trx.updateTable('password_reset_tokens').set({ used_at: new Date() }).where('user_id', '=', userId).where('used_at', 'is', null).execute();
      await this.signOut(trx, userId);
      await this.audit.record(trx, { tenantId: actor.tid, actorType: 'staff', actorId: actor.sub, action: 'staff.password_reset', entity: 'staff_user', entityId: userId });
      return { id: userId, email: cur.email, initialPassword };
    });
  }

  async update(actor: AccessClaims, userId: string, patch: PatchInput) {
    return withTenant(this.db, actor.tid, async (trx) => {
      const cur = await this.editable(trx, actor, userId);

      const role = patch.role ?? (cur.role as StaffRole);
      // Actually changing the role (without explicit permissions) resets permissions to that role's preset;
      // re-sending the current role keeps any custom permissions.
      const roleChanged = patch.role !== undefined && patch.role !== cur.role;
      const permissions: string[] = patch.permissions ?? (roleChanged ? ROLE_PRESETS[role] : cur.permissions);
      const status = patch.status ?? cur.status;
      assertWithinCaller(actor, permissions);
      // Every non-owner role counts, but only while active: becoming active (re-enable) takes an assistant seat.
      if (status === 'active' && cur.status !== 'active') {
        await this.limits.assertCanCreate(trx, actor.tid, 'assistant').catch((e: unknown) => {
          throw e instanceof PlanLimitError ? e.toHttp() : e;
        });
      }
      await trx
        .updateTable('memberships')
        .set({ role, permissions: [...permissions], status })
        .where('user_id', '=', userId)
        .execute();

      const audit = (action: 'staff.permissions_changed' | 'staff.disabled' | 'staff.enabled', data: object) =>
        this.audit.record(trx, { tenantId: actor.tid, actorType: 'staff', actorId: actor.sub, action, entity: 'staff_user', entityId: userId, data });
      const sameSet = (a: string[], b: string[]) => a.length === b.length && [...a].sort().join() === [...b].sort().join();
      if (role !== cur.role || !sameSet(permissions, cur.permissions)) {
        await audit('staff.permissions_changed', {
          before: { role: cur.role, permissions: cur.permissions },
          after: { role, permissions },
        });
      }
      if (status === 'disabled' && cur.status !== 'disabled') {
        await this.signOut(trx, userId);
        await audit('staff.disabled', {});
      }
      if (status === 'active' && cur.status === 'disabled') await audit('staff.enabled', {});
      return this.view({ ...cur, role, permissions, status });
    });
  }
}
