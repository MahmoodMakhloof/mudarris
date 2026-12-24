import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { ENV, type Env } from '../config/env.module';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { newFamilyCode, newReferralCode } from '../billing/referral-code';
import { PLAN_CATALOG, type PlanCatalog } from '../billing/plan-catalog';
import { KyselyReferralRepo } from '../billing/referral.repo';
import { recordAttribution, resolveRef, type ResolvedRef } from '../billing/referral.service';
import { trialEndsAtFor } from '../billing/subscription-machine';
import { lockTenantSeq } from '../sync/sync-writer';
import { ALL_PERMISSIONS } from '../permissions/permission.enum';
import { TURNSTILE_VERIFIER, type TurnstileVerifier } from '../registrations/turnstile';
import { claimSlug } from '../settings/profile.service';
import { GENDER_OF_HONORIFIC, splitTeacherName, type Honorific } from '../settings/teacher-name';
import { withTenant } from '../tenancy/with-tenant';
import { hashPassword, verifyPassword } from './passwords';
import { IssuedTokens, membershipForUser, sha256, TokensService } from './tokens';

export interface SignupInput {
  email: string;
  password: string;
  displayName: string;
  teacherName: string;
  /** The title chosen on the form; without it a title typed into teacherName is used, else the column default. */
  honorific?: Honorific;
  /** Canonical Egyptian mobile (validated by the caller), or null. */
  phone?: string | null;
  /** Referral/invite code from the join link (`T-…` or `fam_…`); stored as typed, resolved after the first payment. */
  ref?: string;
  /** Page address to claim in the signup transaction (validated by the caller). */
  slug?: string;
}

// A valid argon2id hash of a random string, verified against when the email is unknown
// so unknown-email and wrong-password cost the same.
let dummyHash: Promise<string> | undefined;
const getDummyHash = () => (dummyHash ??= hashPassword(newId()));

const isUniqueViolation = (e: unknown) => (e as { code?: string })?.code === '23505';

@Injectable()
export class AuthService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly tokens: TokensService,
    private readonly audit: AuditService,
    @Inject(ENV) private readonly env: Env,
    @Inject(TURNSTILE_VERIFIER) private readonly turnstile: TurnstileVerifier,
    @Inject(PLAN_CATALOG) private readonly plans: PlanCatalog,
  ) {
    // Not injected: BillingModule -> SyncModule -> AuthModule would make a module cycle. The repo is stateless over `db`.
    this.referralRepo = new KyselyReferralRepo(db);
  }

  private readonly referralRepo: KyselyReferralRepo;

  /** Resolves a typed referral ref; signup must never fail because of it, so any error means "no attribution". */
  private async resolveSignupRef(ref: string | undefined): Promise<ResolvedRef | null> {
    if (!ref) return null;
    try {
      return await this.referralRepo.platform((trx) => resolveRef(this.referralRepo, trx, ref));
    } catch {
      return null;
    }
  }

  private session(
    t: IssuedTokens,
    user: { id: string; email: string; displayName: string },
    tenant: { id: string; displayName: string },
  ) {
    return { accessToken: t.accessToken, refreshToken: t.refreshToken, user, tenant };
  }

  /**
   * Creates tenant, profile, owner user and membership in one transaction. Turnstile (when enabled)
   * is checked before the argon2 hash (SignupThrottleGuard has already run), but ONLY when the caller passes
   * `captcha` (the web route does; the in-app route cannot render Turnstile and passes none: Ruling P5-SIGNUP). With `slug`, claimSlug
   * runs in the same READ COMMITTED transaction; slug_taken aborts it, so nothing is created.
   */
  async signup(input: SignupInput, captcha?: { turnstileToken?: string; ip: string }) {
    if (
      captcha &&
      this.env.TURNSTILE_ENABLED &&
      !(captcha.turnstileToken && (await this.turnstile.verify(captcha.turnstileToken, captcha.ip)))
    ) {
      throw apiError(403, 'captcha_failed', 'Captcha verification failed');
    }
    const tenantId = newId();
    const userId = newId();
    // «أ. سامي» / «مستر أحمد»: the title is the profile's honorific, not part of the name (teacher-name.ts).
    const teacher = splitTeacherName(input.teacherName);
    const honorific = input.honorific ?? teacher.honorific;
    const passwordHash = await hashPassword(input.password);
    const resolvedRef = await this.resolveSignupRef(input.ref);
    try {
      // tenants/staff_users are not tenant-scoped; the membership insert needs the new tenant context.
      return await withTenant(this.db, tenantId, async (trx) => {
        // Referral code is unique: ON CONFLICT DO NOTHING + retry (a failed insert would abort the transaction).
        for (let attempt = 0; ; attempt++) {
          if (attempt >= 10) throw new Error('could not allocate a referral code');
          const inserted = await trx
            .insertInto('tenants')
            .values({ id: tenantId, slug: null, display_name: teacher.name, referral_code: newReferralCode() })
            .onConflict((oc) => oc.column('referral_code').doNothing())
            .returning('id')
            .executeTakeFirst();
          if (inserted) break;
        }
        // Same insert as PUT /profile/slug (history-hold rules). Its 409 slug_taken propagates and aborts this trx.
        if (input.slug !== undefined) await claimSlug(trx, tenantId, input.slug);
        // Signup now writes a synced table (R6): take the tenant seq lock first. It can only follow the
        // tenants insert (tenant_sync_state references it); nobody else can see this tenant yet.
        await lockTenantSeq(trx, tenantId);
        await trx
          .insertInto('teacher_profiles')
          .values({
            tenant_id: tenantId,
            display_name: teacher.name,
            ...(honorific ? { honorific, gender: GENDER_OF_HONORIFIC[honorific] } : {}),
          })
          .execute();
        await trx
          .insertInto('staff_users')
          .values({ id: userId, email: input.email, password_hash: passwordHash, display_name: input.displayName, phone: input.phone ?? null })
          .execute();
        await trx
          .insertInto('memberships')
          .values({ id: newId(), tenant_id: tenantId, user_id: userId, role: 'owner', permissions: [...ALL_PERMISSIONS] })
          .execute();
        // The free trial the admin set (billing_settings), no card. tenants.status already defaults to 'trial'.
        const settings = await this.plans.settings(trx);
        const trialPlan = await this.plans.get(trx, settings.trialPlanCode);
        const trialEndsAt = trialEndsAtFor(new Date(), settings.trialDays);
        await trx
          .insertInto('subscriptions')
          .values({
            id: newId(),
            tenant_id: tenantId,
            plan_code: trialPlan.code,
            interval: 'month',
            price_egp: '0.00',
            status: 'trial',
            trial_ends_at: trialEndsAt,
          })
          .execute();
        for (let attempt = 0; ; attempt++) {
          if (attempt >= 10) throw new Error('could not allocate a family invite code');
          const link = await trx
            .insertInto('family_invite_links')
            .values({ tenant_id: tenantId, code: newFamilyCode() })
            .onConflict((oc) => oc.column('code').doNothing())
            .returning('tenant_id')
            .executeTakeFirst();
          if (link) break;
        }
        await trx
          .insertInto('tenant_billing_summary')
          .values({
            tenant_id: tenantId,
            plan_code: trialPlan.code,
            plan_name: trialPlan.nameAr,
            status: 'trial',
            trial_ends_at: trialEndsAt,
            max_students: trialPlan.maxStudents,
            max_assistants: trialPlan.maxAssistants,
          })
          .execute();
        const t = await this.tokens.issueTokens(userId, tenantId, null, undefined, trx);
        // Attribution is written once, here, and never again (guarded in SQL and in recordAttribution).
        try {
          await sql`savepoint referral_attribution`.execute(trx);
          await recordAttribution(this.referralRepo, trx, tenantId, input.ref, resolvedRef);
          await sql`release savepoint referral_attribution`.execute(trx);
        } catch {
          await sql`rollback to savepoint referral_attribution`.execute(trx);
        }
        await this.audit.record(trx, {
          tenantId,
          actorType: 'staff',
          actorId: userId,
          action: 'auth.signup',
          entity: 'tenant',
          entityId: tenantId,
        });
        return this.session(
          t,
          { id: userId, email: input.email, displayName: input.displayName },
          { id: tenantId, displayName: teacher.name },
        );
        // claimSlug requires READ COMMITTED (explicit, so a changed DB default cannot weaken it).
      }, { isolation: 'read committed' });
    } catch (e) {
      if (isUniqueViolation(e)) throw apiError(409, 'email_taken', 'Email is already registered');
      throw e;
    }
  }

  async login(email: string, password: string, deviceName: string | null) {
    const user = await this.db
      .selectFrom('staff_users')
      .select(['id', 'email', 'display_name', 'password_hash', 'must_change_password'])
      .where('email', '=', email)
      .executeTakeFirst();
    const ok = await verifyPassword(user?.password_hash ?? (await getDummyHash()), password);
    const m = user && ok ? await membershipForUser(this.db, user.id) : undefined;
    if (!user || !ok || !m || m.status !== 'active') {
      // Outside any tenant context: tenant_id NULL is allowed by the audit_log insert policy. Never log the password.
      await this.audit.record(this.db, {
        tenantId: null,
        actorType: 'staff',
        actorId: null,
        action: 'auth.login_failed',
        entity: 'staff_user',
        data: { email },
      });
      throw apiError(401, 'invalid_credentials', 'Invalid email or password');
    }
    const { t, tenant } = await withTenant(this.db, m.tenant_id, async (trx) => {
      const t = await this.tokens.issueTokens(user.id, m.tenant_id, deviceName, undefined, trx);
      await this.audit.record(trx, {
        tenantId: m.tenant_id,
        actorType: 'staff',
        actorId: user.id,
        action: 'auth.login',
        entity: 'staff_user',
        entityId: user.id,
      });
      const tenant = await trx
        .selectFrom('tenants')
        .select(['id', 'display_name'])
        .where('id', '=', m.tenant_id)
        .executeTakeFirstOrThrow();
      return { t, tenant };
    });
    return {
      ...this.session(
        t,
        { id: user.id, email: user.email, displayName: user.display_name },
        { id: tenant.id, displayName: tenant.display_name },
      ),
      mustChangePassword: user.must_change_password,
    };
  }

  private revokeFamily(familyId: string, exec: Kysely<DB> = this.db) {
    return exec
      .updateTable('refresh_tokens')
      .set({ revoked_at: new Date() })
      .where('family_id', '=', familyId)
      .where('revoked_at', 'is', null)
      .execute();
  }

  async refresh(refreshToken: string) {
    const row = await this.db
      .selectFrom('refresh_tokens')
      .selectAll()
      .where('token_hash', '=', sha256(refreshToken))
      .executeTakeFirst();
    if (!row) throw apiError(401, 'invalid_token', 'Invalid refresh token');
    const reused = async () => {
      await this.revokeFamily(row.family_id);
      // Own committed statement (not inside any throwing transaction), so it survives the 401.
      const owner = await membershipForUser(this.db, row.user_id);
      const entry = {
        tenantId: owner?.tenant_id ?? null,
        actorType: 'staff' as const,
        actorId: row.user_id,
        action: 'auth.token_reused' as const,
        entity: 'refresh_token',
        entityId: row.id,
        data: { family_id: row.family_id },
      };
      if (entry.tenantId) await withTenant(this.db, entry.tenantId, (trx) => this.audit.record(trx, entry));
      else await this.audit.record(this.db, entry);
      return apiError(401, 'token_reused', 'Refresh token was already used');
    };
    if (row.rotated_at || row.revoked_at) throw await reused();
    if (new Date(row.expires_at) <= new Date()) throw apiError(401, 'invalid_token', 'Refresh token expired');
    const m = await membershipForUser(this.db, row.user_id);
    if (!m || m.status !== 'active') throw apiError(401, 'invalid_token', 'Invalid refresh token');

    // Atomic rotation: only one concurrent caller can flip rotated_at from NULL.
    const next = await this.db.transaction().execute(async (trx) => {
      const won = await trx
        .updateTable('refresh_tokens')
        .set({ rotated_at: new Date() })
        .where('id', '=', row.id)
        .where('rotated_at', 'is', null)
        .where('revoked_at', 'is', null)
        .returning('id')
        .executeTakeFirst();
      if (!won) return null;
      return this.tokens.issueTokens(row.user_id, m.tenant_id, row.device_name, row.family_id, trx);
    });
    if (!next) throw await reused();
    return { accessToken: next.accessToken, refreshToken: next.refreshToken };
  }

  /** Revokes the refresh family; with `pushToken`, also deletes the user's staff device holding it (in the membership's tenant). */
  async logout(refreshToken: string, pushToken?: string): Promise<void> {
    const row = await this.db
      .selectFrom('refresh_tokens')
      .select(['id', 'family_id', 'user_id'])
      .where('token_hash', '=', sha256(refreshToken))
      .executeTakeFirst();
    if (!row) return;
    const m = await membershipForUser(this.db, row.user_id);
    const run = async (trx: Kysely<DB>) => {
      await this.revokeFamily(row.family_id, trx);
      if (pushToken !== undefined && m) {
        await trx.deleteFrom('staff_devices').where('user_id', '=', row.user_id).where('push_token', '=', pushToken).execute();
      }
      await this.audit.record(trx, {
        tenantId: m?.tenant_id ?? null,
        actorType: 'staff',
        actorId: row.user_id,
        action: 'auth.logout',
        entity: 'refresh_token',
        entityId: row.id,
        data: { family_id: row.family_id },
      });
    };
    if (m) await withTenant(this.db, m.tenant_id, run);
    else await this.db.transaction().execute(run);
  }

  /**
   * Revokes every other refresh family of the user; `keepRefreshToken` (required, must be the caller's live
   * token) identifies the family to keep. The token is checked before the password, so a bad token never
   * reveals whether the password guess was right.
   */
  async changePassword(
    userId: string,
    tenantId: string,
    currentPassword: string,
    newPassword: string,
    keepRefreshToken: string,
  ) {
    const keep = await this.db
      .selectFrom('refresh_tokens')
      .select(['family_id', 'expires_at'])
      .where('token_hash', '=', sha256(keepRefreshToken))
      .where('user_id', '=', userId)
      .where('revoked_at', 'is', null)
      .where('rotated_at', 'is', null)
      .executeTakeFirst();
    if (!keep || new Date(keep.expires_at) <= new Date()) throw apiError(401, 'invalid_token', 'Invalid refresh token');
    const user = await this.db
      .selectFrom('staff_users')
      .select('password_hash')
      .where('id', '=', userId)
      .executeTakeFirst();
    // 400, not 401: a wrong current password is not an expired session.
    if (!user || !(await verifyPassword(user.password_hash, currentPassword))) {
      throw apiError(400, 'wrong_password', 'Current password is incorrect');
    }
    const hash = await hashPassword(newPassword);
    await withTenant(this.db, tenantId, async (trx) => {
      await trx
        .updateTable('staff_users')
        .set({ password_hash: hash, must_change_password: false })
        .where('id', '=', userId)
        .execute();
      await trx
        .updateTable('refresh_tokens')
        .set({ revoked_at: new Date() })
        .where('user_id', '=', userId)
        .where('revoked_at', 'is', null)
        .where('family_id', '!=', keep.family_id)
        .execute();
      // Push devices re-register after a password change (same rule as password reset and disable).
      await trx.deleteFrom('staff_devices').where('user_id', '=', userId).execute();
      // A password change voids every outstanding reset link.
      await trx
        .updateTable('password_reset_tokens')
        .set({ used_at: new Date() })
        .where('user_id', '=', userId)
        .where('used_at', 'is', null)
        .execute();
      await this.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: userId,
        action: 'auth.password_changed',
        entity: 'staff_user',
        entityId: userId,
      });
    });
  }
}
