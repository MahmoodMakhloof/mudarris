import { Body, Controller, Get, HttpCode, Param, Post, Query, Req } from '@nestjs/common';
import { z } from 'zod';
import { ParseUuidOr404Pipe } from '../common/uuid';
import { parseBody } from '../common/validate';
import type { AdminIdentity } from './admin-auth.service';
import { AdminAuthenticated } from './admin-jwt.guard';
import { AdminTenantsService } from './admin-tenants.service';

const noQuery = z.object({}).strict();

/**
 * Platform admin pages' data: platform stats, the tenant list/detail, a tenant's audit log and suspend/restore.
 * Bearer admin access token only (AdminJwtGuard); staff tokens are 401. No cookie, so no CSRF guard.
 */
@Controller('admin')
@AdminAuthenticated()
export class AdminTenantsController {
  constructor(private readonly tenants: AdminTenantsService) {}

  @Get('stats')
  stats(@Query() query: unknown) {
    parseBody(noQuery, query);
    return this.tenants.stats();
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
}
