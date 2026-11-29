import { CanActivate, ExecutionContext, Inject, Injectable, SetMetadata } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { Kysely, sql } from 'kysely';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { IS_PUBLIC } from './public.decorator';
import { AccessClaims, TokensService } from './tokens';

export const ALLOW_MUST_CHANGE_PASSWORD = 'allowMustChangePassword';
/** Marks a route reachable while the user still has to change their password. */
export const AllowMustChangePassword = () => SetMetadata(ALLOW_MUST_CHANGE_PASSWORD, true);

@Injectable()
export class JwtGuard implements CanActivate {
  constructor(
    private readonly tokens: TokensService,
    private readonly reflector: Reflector,
    @Inject(KYSELY) private readonly db: Kysely<DB>,
  ) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    if (this.reflector.getAllAndOverride<boolean>(IS_PUBLIC, [ctx.getHandler(), ctx.getClass()])) return true;
    const req = ctx.switchToHttp().getRequest<{ headers: Record<string, string | undefined>; user?: AccessClaims }>();
    const header = req.headers.authorization;
    const token = header?.startsWith('Bearer ') ? header.slice(7).trim() : undefined;
    if (!token) throw apiError(401, 'unauthorized', 'Missing access token');
    let claims: AccessClaims;
    try {
      claims = this.tokens.verifyAccess(token);
    } catch {
      throw apiError(401, 'unauthorized', 'Invalid or expired access token');
    }
    // One query: password flag + membership status (memberships is RLS-forced, hence the definer function).
    const r = await sql<{
      must_change_password: boolean;
      tenant_id: string | null;
      status: string | null;
      role: string | null;
      permissions: string[] | null;
    }>`
      select u.must_change_password, m.tenant_id, m.status, m.role, m.permissions
      from staff_users u
      left join lateral auth_membership_for_user(u.id) m on true
      where u.id = ${claims.sub}::uuid`.execute(this.db);
    const user = r.rows[0];
    if (!user) throw apiError(401, 'unauthorized', 'Unknown user');
    if (user.status !== 'active') throw apiError(401, 'unauthorized', 'Account is not active');
    // Role/permissions below belong to this membership: never pair them with a different tenant.
    if (user.tenant_id !== claims.tid) throw apiError(401, 'unauthorized', 'Token tenant does not match membership');
    const allowed = this.reflector.getAllAndOverride<boolean>(ALLOW_MUST_CHANGE_PASSWORD, [
      ctx.getHandler(),
      ctx.getClass(),
    ]);
    if (user.must_change_password && !allowed) {
      throw apiError(403, 'must_change_password', 'Password change required');
    }
    // Role/permissions come from the DB row read above, never from the (up to 15 min stale) JWT.
    req.user = { sub: claims.sub, tid: claims.tid, role: user.role ?? claims.role, perms: user.permissions ?? [] };
    return true;
  }
}
