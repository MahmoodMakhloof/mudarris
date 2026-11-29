import { CanActivate, ExecutionContext, Inject, Injectable, SetMetadata } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { Kysely } from 'kysely';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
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
    const user = await this.db
      .selectFrom('staff_users')
      .select('must_change_password')
      .where('id', '=', claims.sub)
      .executeTakeFirst();
    if (!user) throw apiError(401, 'unauthorized', 'Unknown user');
    const allowed = this.reflector.getAllAndOverride<boolean>(ALLOW_MUST_CHANGE_PASSWORD, [
      ctx.getHandler(),
      ctx.getClass(),
    ]);
    if (user.must_change_password && !allowed) {
      throw apiError(403, 'must_change_password', 'Password change required');
    }
    req.user = { sub: claims.sub, tid: claims.tid, role: claims.role, perms: claims.perms };
    return true;
  }
}
