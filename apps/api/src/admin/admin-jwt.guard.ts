import { applyDecorators, CanActivate, ExecutionContext, Inject, Injectable, UseGuards } from '@nestjs/common';
import { verify } from 'jsonwebtoken';
import { Public } from '../auth/public.decorator';
import { apiError } from '../common/api-error';
import { isUuid } from '../common/uuid';
import { ENV, type Env } from '../config/env.module';
import { AdminAuthService, type AdminIdentity } from './admin-auth.service';

export interface AdminRequest {
  headers: Record<string, string | string[] | undefined>;
  admin?: AdminIdentity;
}

const unauthorized = () => apiError(401, 'unauthorized', 'Admin authentication required');

/**
 * Platform admin access: `Authorization: Bearer <admin token>`, HS256 under ADMIN_JWT_SECRET (never the staff
 * JWT_SECRET), claim `typ === 'admin'`, and an active admin row (re-read on every request, so disabling an
 * admin takes effect at once). Sets `req.admin`. Staff tokens fail the signature; staff-shaped claims fail `typ`.
 */
@Injectable()
export class AdminJwtGuard implements CanActivate {
  constructor(
    @Inject(ENV) private readonly env: Pick<Env, 'ADMIN_JWT_SECRET'>,
    private readonly admins: AdminAuthService,
  ) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const req = ctx.switchToHttp().getRequest<AdminRequest>();
    const header = req.headers.authorization;
    const token = typeof header === 'string' && header.startsWith('Bearer ') ? header.slice(7).trim() : undefined;
    if (!token) throw unauthorized();
    let claims: unknown;
    try {
      claims = verify(token, this.env.ADMIN_JWT_SECRET, { algorithms: ['HS256'] });
    } catch {
      throw unauthorized();
    }
    const c = claims as Partial<Record<string, unknown>> | null;
    if (typeof c !== 'object' || c === null || c.typ !== 'admin' || !isUuid(c.sub)) throw unauthorized();
    const admin = await this.admins.findActiveAdmin(c.sub.toLowerCase());
    if (!admin) throw unauthorized();
    req.admin = { id: admin.id, email: admin.email };
    return true;
  }
}

/**
 * Class- or route-level marker for platform admin routes: opts out of the staff JwtGuard/PermissionGuard
 * (`@Public()`) and requires an admin access token instead (AdminJwtGuard).
 */
export const AdminAuthenticated = () => applyDecorators(Public(), UseGuards(AdminJwtGuard));
