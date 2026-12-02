import { createHash, randomBytes } from 'node:crypto';
import { Inject, Injectable } from '@nestjs/common';
import { sign, verify } from 'jsonwebtoken';
import { Kysely, sql } from 'kysely';
import { ENV, Env } from '../config/env.module';
import { newId } from '../common/ids';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';

export const ACCESS_TTL_SECONDS = 15 * 60;
export const REFRESH_TTL_MS = 60 * 24 * 60 * 60 * 1000;

export interface AccessClaims {
  sub: string;
  tid: string;
  role: string;
  perms: string[];
}

export interface IssuedTokens {
  accessToken: string;
  refreshToken: string;
  membership: { tenantId: string; role: string; permissions: string[] };
}

export const sha256 = (s: string): Buffer => createHash('sha256').update(s).digest();

/** Membership lookup through the SECURITY DEFINER function (memberships is RLS-forced). */
export async function membershipForUser(db: Kysely<DB>, userId: string) {
  const r = await sql<{ tenant_id: string; role: string; permissions: string[]; status: string }>`
    select * from auth_membership_for_user(${userId}::uuid)`.execute(db);
  return r.rows[0];
}

@Injectable()
export class TokensService {
  private readonly secret: string;

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(ENV) env: Env,
  ) {
    this.secret = env.JWT_SECRET;
  }

  /** Throws on a bad signature/expiry and on any token carrying `typ` (staff tokens never do; admin tokens always do). */
  verifyAccess(token: string): AccessClaims {
    const claims = verify(token, this.secret, { algorithms: ['HS256'] });
    if (typeof claims !== 'object' || claims === null || 'typ' in claims) throw new Error('not a staff access token');
    return claims as AccessClaims;
  }

  /**
   * Issues an access token plus a fresh refresh token in `familyId` (a new family
   * when omitted). `exec` lets callers keep it inside their own transaction.
   */
  async issueTokens(
    userId: string,
    tenantId: string,
    deviceName: string | null,
    familyId: string = newId(),
    exec: Kysely<DB> = this.db,
  ): Promise<IssuedTokens> {
    const m = await membershipForUser(exec, userId);
    if (!m || m.tenant_id !== tenantId || m.status !== 'active') {
      throw new Error('no active membership for token issuance');
    }
    const refreshToken = randomBytes(32).toString('base64url');
    await exec
      .insertInto('refresh_tokens')
      .values({
        id: newId(),
        user_id: userId,
        family_id: familyId,
        token_hash: sha256(refreshToken),
        expires_at: new Date(Date.now() + REFRESH_TTL_MS),
        rotated_at: null,
        revoked_at: null,
        device_name: deviceName,
      })
      .execute();
    const claims: AccessClaims = { sub: userId, tid: tenantId, role: m.role, perms: m.permissions };
    const accessToken = sign(claims, this.secret, { algorithm: 'HS256', expiresIn: ACCESS_TTL_SECONDS });
    return {
      accessToken,
      refreshToken,
      membership: { tenantId, role: m.role, permissions: m.permissions },
    };
  }
}
