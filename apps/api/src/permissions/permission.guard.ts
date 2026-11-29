import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { IS_PUBLIC } from '../auth/public.decorator';
import type { AccessClaims } from '../auth/tokens';
import { apiError } from '../common/api-error';
import { AUTHENTICATED_ONLY, REQUIRED_PERMISSIONS } from './require-permission.decorator';

/** Runs after JwtGuard. Fails closed: a non-owner needs an explicit @RequirePermission, @AuthenticatedOnly or @Public. */
@Injectable()
export class PermissionGuard implements CanActivate {
  constructor(private readonly reflector: Reflector) {}

  canActivate(ctx: ExecutionContext): boolean {
    const targets = [ctx.getHandler(), ctx.getClass()];
    if (this.reflector.getAllAndOverride<boolean>(IS_PUBLIC, targets)) return true;
    const user = ctx.switchToHttp().getRequest<{ user?: AccessClaims }>().user;
    if (!user) throw apiError(401, 'unauthorized', 'Authentication required');
    if (user.role === 'owner') return true;
    if (this.reflector.getAllAndOverride<boolean>(AUTHENTICATED_ONLY, targets)) return true;
    const required = this.reflector.getAllAndOverride<string[] | undefined>(REQUIRED_PERMISSIONS, targets);
    if (required && required.every((p) => user.perms.includes(p))) return true;
    throw apiError(403, 'forbidden', 'You do not have permission to do this');
  }
}
