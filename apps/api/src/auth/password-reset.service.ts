import { randomBytes } from 'node:crypto';
import { Inject, Injectable, Logger } from '@nestjs/common';
import { Kysely } from 'kysely';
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

const requestBody = z.object({ email: z.string().trim().toLowerCase().pipe(z.email()) });

const invalidToken = () => apiError(400, 'invalid_token', 'Invalid or expired reset link');

const escapeHtml = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

/** The Arabic reset email (RTL html plus plain text). Pure; the link is the only secret in it. */
export function resetEmail(to: string, displayName: string, link: string): EmailMessage {
  const subject = 'إعادة تعيين كلمة المرور — مدرِس';
  const lines = [
    `مرحبًا ${displayName}،`,
    'وصلنا طلب لإعادة تعيين كلمة المرور لحسابك على مدرِس.',
    'لتعيين كلمة مرور جديدة افتح الرابط التالي. الرابط صالح لمدة 30 دقيقة ولمرة واحدة فقط:',
    link,
    'إذا لم تطلب إعادة تعيين كلمة المرور، يمكنك تجاهل هذه الرسالة، ولن تتغير كلمة المرور.',
  ];
  const [hello, why, how, , ignore] = lines.map(escapeHtml);
  const href = escapeHtml(link);
  const html =
    `<!doctype html><html lang="ar" dir="rtl"><body dir="rtl" style="font-family:Tahoma,Arial,sans-serif;text-align:right">` +
    `<p>${hello}</p><p>${why}</p><p>${how}</p>` +
    `<p><a href="${href}" style="display:inline-block;padding:10px 18px;background:#1c1b19;color:#f3e7c9;text-decoration:none;border-radius:6px">إعادة تعيين كلمة المرور</a></p>` +
    `<p style="direction:ltr;text-align:left;word-break:break-all;font-size:12px">${href}</p>` +
    `<p>${ignore}</p></body></html>`;
  return { to, subject, text: lines.join('\n\n'), html };
}

/**
 * Staff password reset by email (Phase 2d). The token is 32 random bytes (base64url), stored only as
 * its sha256, valid 30 minutes and single use. `request` answers the same way whether or not the
 * email belongs to anyone, and never waits for the email to go out. Tokens are never logged.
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

  /** Always resolves (the caller answers 202). Issues a token and sends the email only for an active staff member. */
  async request(body: unknown): Promise<void> {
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

    const token = randomBytes(32).toString('base64url');
    const now = new Date(this.clock());
    await withTenant(this.db, m.tenant_id, async (trx) => {
      await trx
        .updateTable('password_reset_tokens')
        .set({ used_at: now })
        .where('user_id', '=', user.id)
        .where('used_at', 'is', null)
        .execute();
      await trx
        .insertInto('password_reset_tokens')
        .values({
          id: newId(),
          user_id: user.id,
          token_hash: sha256(token),
          created_at: now,
          expires_at: new Date(now.getTime() + RESET_TTL_MS),
          used_at: null,
        })
        .execute();
      await this.audit.record(trx, {
        tenantId: m.tenant_id,
        actorType: 'staff',
        actorId: user.id,
        action: 'auth.password_reset_requested',
        entity: 'staff_user',
        entityId: user.id,
      });
    });

    // Off the request path (C12): the 202 never depends on the provider. Never awaited, never logs the token.
    // M2: started in a microtask, so even a sender that throws synchronously lands in the catch.
    const link = `${this.env.APP_WEB_URL}/reset-password#token=${token}`;
    void Promise.resolve()
      .then(() => this.email.send(resetEmail(user.email, user.display_name, link)))
      .catch((err: unknown) => {
        const msg = (err instanceof Error ? err.message : 'unknown error').split(token).join('[redacted]');
        this.logger.warn(`password reset email failed: ${msg}`);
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
