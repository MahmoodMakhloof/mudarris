import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { IS_PUBLIC } from '../auth/public.decorator';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { ANY_PERMISSIONS, AUTHENTICATED_ONLY, REQUIRED_PERMISSIONS } from './require-permission.decorator';

/**
 * Runs after JwtGuard. Fails closed: a non-owner needs an explicit @RequirePermission, @RequireAnyPermission, @AuthenticatedOnly or @Public.
 * @AuthenticatedOnly never loosens a @RequirePermission declared on the class or the handler.
 */
@Injectable()
export class PermissionGuard implements CanActivate {
  constructor(private readonly reflector: Reflector) {}

  canActivate(ctx: ExecutionContext): boolean {
    const targets = [ctx.getHandler(), ctx.getClass()];
    if (this.reflector.getAllAndOverride<boolean>(IS_PUBLIC, targets)) return true;
    const user = ctx.switchToHttp().getRequest<{ user?: AccessClaims }>().user;
    if (!user) throw apiError(401, 'unauthorized', 'Authentication required');
    if (user.role === 'owner') return true;
    // Class- and handler-level requirements add up: every listed permission is needed.
    const required = this.reflector.getAllAndMerge<string[]>(REQUIRED_PERMISSIONS, targets);
    // @RequireAnyPermission: one list per target (handler, class); each list needs at least one hit.
    const anyLists = targets.map((t) => this.reflector.get<string[] | undefined>(ANY_PERMISSIONS, t)).filter((l): l is string[] => Array.isArray(l));
    if (required.length > 0 || anyLists.length > 0) {
      if (required.every((p) => user.perms.includes(p)) && anyLists.every((l) => l.some((p) => user.perms.includes(p)))) return true;
    } else if (this.reflector.getAllAndOverride<boolean>(AUTHENTICATED_ONLY, targets)) {
      return true;
    }
    throw apiError(403, 'forbidden', 'You do not have permission to do this');
  }
}
