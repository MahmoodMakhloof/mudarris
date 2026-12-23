import { CanActivate, ExecutionContext, HttpException, Injectable } from '@nestjs/common';
import { AdminJwtGuard } from './admin-jwt.guard';
import { AdminGuard } from './admin.guard';

/**
 * The billing admin routes answer to two callers: the admin pages (a signed-in admin's access token, AdminJwtGuard,
 * which sets `req.admin` so every change is audited under that person) and scripts (the shared ADMIN_API_TOKEN,
 * AdminGuard, which names nobody). Either one is enough; anything else is AdminJwtGuard's 401.
 */
@Injectable()
export class AdminAnyGuard implements CanActivate {
  constructor(
    private readonly shared: AdminGuard,
    private readonly session: AdminJwtGuard,
  ) {}

  canActivate(ctx: ExecutionContext): boolean | Promise<boolean> {
    try {
      if (this.shared.canActivate(ctx)) return true;
    } catch (e) {
      if (!(e instanceof HttpException) || e.getStatus() !== 401) throw e;
    }
    return this.session.canActivate(ctx);
  }
}
