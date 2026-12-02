import { randomBytes } from 'node:crypto';
import { Inject, Injectable } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import { Kysely } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { hashPassword, verifyPassword } from '../auth/passwords';
import { sha256 } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import { newId } from '../common/ids';
import { ENV, type Env } from '../config/env.module';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { decryptTotpSecret, verifyTotp } from './totp';

/** Admin access token lifetime (seconds). */
export const ADMIN_ACCESS_TTL_SECONDS = 600;
/** Absolute admin session lifetime from login; refresh never extends it. */
export const ADMIN_SESSION_TTL_MS = 12 * 60 * 60 * 1000;

export interface AdminAccessClaims {
  sub: string;
  typ: 'admin';
}

export interface AdminIdentity {
  id: string;
  email: string;
}

// Verified against when the email is unknown or the account disabled, so every failure costs one argon2 verify.
let dummyHash: Promise<string> | undefined;
const getDummyHash = () => (dummyHash ??= hashPassword(newId()));

/** The single answer to every login failure (unknown email, wrong password, wrong/replayed TOTP, disabled). */
const invalidCredentials = () => apiError(401, 'invalid_credentials', 'Invalid email, password or code');
const sessionExpired = () => apiError(401, 'unauthorized', 'Session expired');

/**
 * Platform admin authentication, fully separate from staff auth: its own tables, its own JWT secret
 * (ADMIN_JWT_SECRET) and claim `typ: 'admin'`, and its own refresh sessions with a hard 12 h cap.
 */
@Injectable()
export class AdminAuthService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(ENV) private readonly env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly audit: AuditService,
  ) {}

  /**
   * Password then TOTP. The TOTP step is recorded with a conditional UPDATE (`totp_last_step < step`) in the
   * same transaction as the session, so a code is accepted at most once even under concurrent logins.
   */
  async login(email: string, password: string, totp: string) {
    const admin = await this.db
      .selectFrom('platform_admins')
      .select(['id', 'email', 'password_hash', 'totp_secret_enc', 'totp_last_step', 'status'])
      .where('email', '=', email)
      .executeTakeFirst();
    const passwordOk = await verifyPassword(admin?.password_hash ?? (await getDummyHash()), password);
    const now = this.clock();
    let step: number | undefined;
    if (admin && passwordOk && admin.status === 'active') {
      const r = verifyTotp(decryptTotpSecret(admin.totp_secret_enc, this.env.CODE_ENC_KEY), totp, now, Number(admin.totp_last_step));
      if (r.ok) step = r.step;
    }
    if (!admin || step === undefined) {
      // Never log the password or the code. The email is attacker-chosen but length-capped by the schema.
      await this.audit.record(this.db, {
        tenantId: null,
        actorType: 'admin',
        actorId: null,
        action: 'admin.login_failed',
        entity: 'platform_admin',
        data: { email },
      });
      throw invalidCredentials();
    }
    const refreshToken = randomBytes(32).toString('base64url');
    const won = await this.db.transaction().execute(async (trx) => {
      const used = await trx
        .updateTable('platform_admins')
        .set({ totp_last_step: step })
        .where('id', '=', admin.id)
        .where('status', '=', 'active')
        .where('totp_last_step', '<', String(step))
        .returning('id')
        .executeTakeFirst();
      if (!used) return false;
      await trx
        .insertInto('platform_admin_sessions')
        .values({
          id: newId(),
          admin_id: admin.id,
          token_hash: sha256(refreshToken),
          created_at: new Date(now),
          absolute_expires_at: new Date(now + ADMIN_SESSION_TTL_MS),
          revoked_at: null,
        })
        .execute();
      await this.audit.record(trx, {
        tenantId: null,
        actorType: 'admin',
        actorId: admin.id,
        action: 'admin.login',
        entity: 'platform_admin',
        entityId: admin.id,
      });
      return true;
    });
    // Lost the race for this step to a concurrent login with the same code: a replay.
    if (!won) throw invalidCredentials();
    return {
      accessToken: this.accessToken(admin.id),
      refreshToken,
      maxAgeSeconds: ADMIN_SESSION_TTL_MS / 1000,
      admin: { id: admin.id, email: admin.email },
    };
  }

  /**
   * Rotates the session's refresh token in place, only while the session is unrevoked, before its absolute
   * expiry, and its admin is active. The old token stops working at once (the hash is swapped atomically).
   */
  async refresh(token: string) {
    const now = new Date(this.clock());
    const next = randomBytes(32).toString('base64url');
    const row = await this.db
      .updateTable('platform_admin_sessions as s')
      .set({ token_hash: sha256(next) })
      .from('platform_admins as a')
      .whereRef('a.id', '=', 's.admin_id')
      .where('s.token_hash', '=', sha256(token))
      .where('s.revoked_at', 'is', null)
      .where('s.absolute_expires_at', '>', now)
      .where('a.status', '=', 'active')
      .returning(['s.admin_id', 's.absolute_expires_at'])
      .executeTakeFirst();
    if (!row) throw sessionExpired();
    const maxAgeSeconds = Math.max(1, Math.floor((row.absolute_expires_at.getTime() - now.getTime()) / 1000));
    return { accessToken: this.accessToken(row.admin_id), refreshToken: next, maxAgeSeconds };
  }

  /** Revokes the session of this refresh token, if any. Idempotent. */
  async logout(token: string): Promise<void> {
    await this.db
      .updateTable('platform_admin_sessions')
      .set({ revoked_at: new Date(this.clock()) })
      .where('token_hash', '=', sha256(token))
      .where('revoked_at', 'is', null)
      .execute();
  }

  /** The admin behind an access token, only while the account is active. */
  async findActiveAdmin(id: string): Promise<AdminIdentity | undefined> {
    return this.db
      .selectFrom('platform_admins')
      .select(['id', 'email'])
      .where('id', '=', id)
      .where('status', '=', 'active')
      .executeTakeFirst();
  }

  private accessToken(adminId: string): string {
    const claims: AdminAccessClaims = { sub: adminId, typ: 'admin' };
    return sign(claims, this.env.ADMIN_JWT_SECRET, { algorithm: 'HS256', expiresIn: ADMIN_ACCESS_TTL_SECONDS });
  }
}
