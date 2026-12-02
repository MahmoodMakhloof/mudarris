import { CanActivate, ExecutionContext, Inject, Injectable, SetMetadata } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { Kysely } from 'kysely';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { loadAccessUser, membershipMatchesClaims } from './access-check';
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
    // Staff tokens never carry `typ`; any token that does (e.g. a platform admin token) is not a staff token.
    if (typeof claims !== 'object' || claims === null || 'typ' in claims) {
      throw apiError(401, 'unauthorized', 'Invalid or expired access token');
    }
    const user = await loadAccessUser(this.db, claims.sub);
    if (!user) throw apiError(401, 'unauthorized', 'Unknown user');
    if (user.status !== 'active') throw apiError(401, 'unauthorized', 'Account is not active');
    // Role/permissions below belong to this membership: never pair them with a different tenant.
    if (!membershipMatchesClaims(user, claims)) throw apiError(401, 'unauthorized', 'Token tenant does not match membership');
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
