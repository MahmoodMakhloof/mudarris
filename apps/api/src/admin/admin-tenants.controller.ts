import { Body, Controller, Get, Header, HttpCode, Param, Post, Query, Req } from '@nestjs/common';
import { z } from 'zod';
import { PasswordResetService } from '../auth/password-reset.service';
import { ParseUuidOr404Pipe } from '../common/uuid';
import { parseBody } from '../common/validate';
import type { AdminIdentity } from './admin-auth.service';
import { AdminAuthenticated } from './admin-jwt.guard';
import { AdminTenantsService } from './admin-tenants.service';

const noQuery = z.object({}).strict();

/**
 * Platform admin pages' data: platform stats, the tenant list/detail, a tenant's audit log, suspend/restore, and a new-password
 * link for an owner who is locked out.
 * Bearer admin access token only (AdminJwtGuard); staff tokens are 401. No cookie, so no CSRF guard.
 */
@Controller('admin')
@AdminAuthenticated()
export class AdminTenantsController {
  constructor(
    private readonly tenants: AdminTenantsService,
    private readonly passwords: PasswordResetService,
  ) {}

  @Get('stats')
  stats(@Query() query: unknown) {
    parseBody(noQuery, query);
    return this.tenants.stats();
  }

  /** The teachers who asked to be erased and still wait. Erasing itself happens on the server (mudarris erase-teacher). */
  @Get('erasures')
  erasures(@Query() query: unknown) {
    parseBody(noQuery, query);
    return this.tenants.erasures();
  }

  /** New teachers who stopped somewhere on the first steps. */
  @Get('newcomers')
  newcomers(@Query() query: unknown) {
    parseBody(noQuery, query);
    return this.tenants.newcomers();
  }

  @Get('tenants')
  list(@Query() query: unknown) {
    return this.tenants.list(query);
  }

  @Get('tenants/:id')
  detail(@Param('id', new ParseUuidOr404Pipe('Tenant')) id: string, @Query() query: unknown) {
    parseBody(noQuery, query);
    return this.tenants.detail(id.toLowerCase());
  }

  @Get('tenants/:id/audit')
  audit(@Param('id', new ParseUuidOr404Pipe('Tenant')) id: string, @Query() query: unknown) {
    return this.tenants.auditLog(id.toLowerCase(), query);
  }

  @Post('tenants/:id/status')
  @HttpCode(200)
  setStatus(
    @Req() req: { admin: AdminIdentity },
    @Param('id', new ParseUuidOr404Pipe('Tenant')) id: string,
    @Body() body: unknown,
  ) {
    return this.tenants.setStatus(req.admin.id, id.toLowerCase(), body);
  }

  @Post('tenants/:id/contacted')
  @HttpCode(200)
  contacted(
    @Req() req: { admin: AdminIdentity },
    @Param('id', new ParseUuidOr404Pipe('Tenant')) id: string,
    @Body() body: unknown,
  ) {
    parseBody(noQuery, body ?? {});
    return this.tenants.contacted(req.admin.id, id.toLowerCase());
  }

  @Post('tenants/:id/password-link')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  passwordLink(
    @Req() req: { admin: AdminIdentity },
    @Param('id', new ParseUuidOr404Pipe('Tenant')) id: string,
    @Body() body: unknown,
  ) {
    parseBody(noQuery, body ?? {});
    return this.passwords.linkForOwner(req.admin.id, id.toLowerCase());
  }
}
