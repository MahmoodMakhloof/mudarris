import { randomBytes } from 'node:crypto';
import { Inject, Injectable, Logger } from '@nestjs/common';
import { Kysely, type Transaction } from 'kysely';
import { z } from 'zod';
import { AuditService } from '../audit/audit.service';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import { newId } from '../common/ids';
import { ENV, type Env } from '../config/env.module';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { EMAIL_SENDER, type EmailMessage, type EmailSender } from '../email/email-sender';
import { withTenant } from '../tenancy/with-tenant';
import { hashPassword } from './passwords';
import { membershipForUser, sha256 } from './tokens';

export const RESET_TTL_MS = 30 * 60_000;
/** A link the platform admin hands over himself waits in a chat until the teacher opens it. */
export const ADMIN_LINK_TTL_MS = 24 * 60 * 60_000;

const requestBody = z.object({ email: z.string().trim().toLowerCase().pipe(z.email()) });

const invalidToken = () => apiError(400, 'invalid_token', 'Invalid or expired reset link');

const escapeHtml = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

/** The Arabic reset email (RTL html plus plain text). Pure; the link is the only secret in it. */
export function resetEmail(to: string, displayName: string, link: string): EmailMessage {
  const subject = 'تغيير كلمة السر في مدرِس';
  const lines = [
    `أهلاً ${displayName}،`,
    'وصلنا طلب تغيير كلمة السر لحسابك على مدرِس.',
    'افتح الرابط ده واختار كلمة سر جديدة. بيشتغل مرة واحدة، ولمدة 30 دقيقة:',
    link,
    'لو مش إنت اللي طلبت، سيب الرسالة دي، وكلمة السر هتفضل زي ما هي.',
  ];
  const [hello, why, how, , ignore] = lines.map(escapeHtml);
  const href = escapeHtml(link);
  const html =
    `<!doctype html><html lang="ar" dir="rtl"><body dir="rtl" style="font-family:Tahoma,Arial,sans-serif;text-align:right">` +
    `<p>${hello}</p><p>${why}</p><p>${how}</p>` +
    `<p><a href="${href}" style="display:inline-block;padding:12px 22px;background:#0B7A5C;color:#FFFFFF;font-weight:bold;text-decoration:none;border-radius:12px">اختار كلمة سر جديدة</a></p>` +
    `<p style="direction:ltr;text-align:left;word-break:break-all;font-size:12px">${href}</p>` +
    `<p>${ignore}</p></body></html>`;
  return { to, subject, text: lines.join('\n\n'), html };
}

/**
 * Staff password reset by email (Phase 2d). The token is 32 random bytes (base64url), stored only as
 * its sha256, valid 30 minutes and single use. `request` answers the same way whether or not the
 * email belongs to anyone, and never waits for the email to go out. Tokens are never logged.
 * `linkForOwner` is the same link for a teacher the email cannot reach, given to the platform admin.
 */
@Injectable()
export class PasswordResetService {
  private readonly logger = new Logger('PasswordResetService');

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly audit: AuditService,
    @Inject(EMAIL_SENDER) private readonly email: EmailSender,
    @Inject(ENV) private readonly env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
  ) {}

  /** Whether a link can be mailed at all: the same for everybody, so it says nothing about an account. */
  get mailsLinks(): boolean {
    return this.email.delivers;
  }

  /** Always resolves (the caller answers 202). Issues a token and sends the email only for an active staff member. */
  async request(body: unknown): Promise<void> {
    if (!this.mailsLinks) return;
    const parsed = requestBody.safeParse(body);
    if (!parsed.success) return;
    const user = await this.db
      .selectFrom('staff_users')
      .select(['id', 'email', 'display_name'])
      .where('email', '=', parsed.data.email)
      .executeTakeFirst();
    // Same two lookups for an unknown email, so the two paths differ only by the short insert transaction.
    const m = await membershipForUser(this.db, user?.id ?? newId());
    if (!user || !m || m.status !== 'active') return;

    const { token, link } = await withTenant(this.db, m.tenant_id, async (trx) => {
      const issued = await this.issue(trx, user.id, RESET_TTL_MS);
      await this.audit.record(trx, {
        tenantId: m.tenant_id,
        actorType: 'staff',
        actorId: user.id,
        action: 'auth.password_reset_requested',
        entity: 'staff_user',
        entityId: user.id,
      });
      return issued;
    });

    // Off the request path (C12): the 202 never depends on the provider. Never awaited, never logs the token.
    // M2: started in a microtask, so even a sender that throws synchronously lands in the catch.
    void Promise.resolve()
      .then(() => this.email.send(resetEmail(user.email, user.display_name, link)))
      .catch((err: unknown) => {
        const msg = (err instanceof Error ? err.message : 'unknown error').split(token).join('[redacted]');
        this.logger.warn(`password reset email failed: ${msg}`);
      });
  }

  /** The user's one live token: an older link stops working when a new one is made. */
  private async issue(trx: Transaction<DB>, userId: string, ttlMs: number) {
    const token = randomBytes(32).toString('base64url');
    const now = new Date(this.clock());
    const expiresAt = new Date(now.getTime() + ttlMs);
    await trx
      .updateTable('password_reset_tokens')
      .set({ used_at: now })
      .where('user_id', '=', userId)
      .where('used_at', 'is', null)
      .execute();
    await trx
      .insertInto('password_reset_tokens')
      .values({ id: newId(), user_id: userId, token_hash: sha256(token), created_at: now, expires_at: expiresAt, used_at: null })
      .execute();
    return { token, link: `${this.env.APP_WEB_URL}/reset-password#token=${token}`, expiresAt };
  }

  /**
   * A reset link for the owner of a tenant, for the platform admin to hand over: he forgot the password and the email
   * does not reach him (or email is not set up at all). It opens the account, so it is audited under the admin's name,
   * and the answer is the only place it ever appears.
   */
  async linkForOwner(adminId: string, tenantId: string) {
    return withTenant(this.db, tenantId, async (trx) => {
      const owner = await trx
        .selectFrom('memberships')
        .innerJoin('staff_users', 'staff_users.id', 'memberships.user_id')
        .select(['staff_users.id', 'staff_users.email'])
        .where('memberships.tenant_id', '=', tenantId)
        .where('memberships.role', '=', 'owner')
        .where('memberships.status', '=', 'active')
        .executeTakeFirst();
      if (!owner) throw apiError(404, 'not_found', 'Tenant not found');
      const { link, expiresAt } = await this.issue(trx, owner.id, ADMIN_LINK_TTL_MS);
      await this.audit.record(trx, {
        tenantId,
        actorType: 'admin',
        actorId: adminId,
        action: 'admin.password_link_issued',
        entity: 'staff_user',
        entityId: owner.id,
      });
      return { email: owner.email, link, expiresAt: expiresAt.toISOString() };
    });
  }

  /**
   * Consumes the token (atomic single use, expiry from CLOCK), sets the new password, voids the user's
   * other reset tokens, revokes every refresh token and deletes their staff push devices, in one transaction.
   */
  async confirm(token: string, newPassword: string): Promise<void> {
    const now = new Date(this.clock());
    const tokenHash = sha256(token);
    const row = await this.db
      .selectFrom('password_reset_tokens')
      .select('user_id')
      .where('token_hash', '=', tokenHash)
      .where('used_at', 'is', null)
      .where('expires_at', '>', now)
      .executeTakeFirst();
    if (!row) throw invalidToken();
    const m = await membershipForUser(this.db, row.user_id);
    if (!m || m.status !== 'active') throw invalidToken();
    const passwordHash = await hashPassword(newPassword);

    await withTenant(this.db, m.tenant_id, async (trx) => {
      // Only one concurrent confirm can flip used_at from NULL; the loser rolls back with invalid_token.
      const won = await trx
        .updateTable('password_reset_tokens')
        .set({ used_at: now })
        .where('token_hash', '=', tokenHash)
        .where('user_id', '=', row.user_id)
        .where('used_at', 'is', null)
        .where('expires_at', '>', now)
        .returning('id')
        .executeTakeFirst();
      if (!won) throw invalidToken();
      await trx
        .updateTable('password_reset_tokens')
        .set({ used_at: now })
        .where('user_id', '=', row.user_id)
        .where('used_at', 'is', null)
        .execute();
      await trx
        .updateTable('staff_users')
        .set({ password_hash: passwordHash, must_change_password: false })
        .where('id', '=', row.user_id)
        .execute();
      await trx
        .updateTable('refresh_tokens')
        .set({ revoked_at: now })
        .where('user_id', '=', row.user_id)
        .where('revoked_at', 'is', null)
        .execute();
      // Push devices re-register after a password reset (same rule as change-password and disable).
      await trx.deleteFrom('staff_devices').where('user_id', '=', row.user_id).execute();
      await this.audit.record(trx, {
        tenantId: m.tenant_id,
        actorType: 'staff',
        actorId: row.user_id,
        action: 'auth.password_reset',
        entity: 'staff_user',
        entityId: row.user_id,
      });
    });
  }
}
