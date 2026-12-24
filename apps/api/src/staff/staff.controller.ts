import { Body, Controller, Get, HttpCode, Param, Patch, Post, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { ParseUuidOr404Pipe } from '../common/uuid';
import { parseBody } from '../common/validate';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { STAFF_ROLES } from '../permissions/role-presets';
import { StaffService } from './staff.service';

const role = z.enum(STAFF_ROLES as [string, ...string[]]);
const permissions = z.array(z.enum(Object.values(Permission) as [string, ...string[]])).max(100);

const createSchema = z.object({
  email: z.string().trim().toLowerCase().pipe(z.email()),
  displayName: z.string().trim().min(1).max(200),
  role,
  permissions: permissions.optional(),
});
const patchSchema = z
  .object({ role: role.optional(), permissions: permissions.optional(), status: z.enum(['active', 'disabled']).optional() })
  .refine((b) => b.role !== undefined || b.permissions !== undefined || b.status !== undefined, {
    message: 'nothing to update',
  });

@Controller('staff')
@RequirePermission(Permission.ManageEmployees)
export class StaffController {
  constructor(private readonly staff: StaffService) {}

  @Post()
  create(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    return this.staff.create(req.user, parseBody(createSchema, body) as never);
  }

  /** For somebody who forgot his: a new password, shown once like the first one. */
  @Post(':id/password')
  @HttpCode(200)
  newPassword(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Staff member')) id: string) {
    return this.staff.newPassword(req.user, id);
  }

  @Get()
  list(@Req() req: { user: AccessClaims }) {
    return this.staff.list(req.user.tid);
  }

  /** `:id` is the staff user id (the same `id` GET /staff returns). */
  @Patch(':id')
  update(@Req() req: { user: AccessClaims }, @Param('id', new ParseUuidOr404Pipe('Staff member')) id: string, @Body() body: unknown) {
    return this.staff.update(req.user, id, parseBody(patchSchema, body) as never);
  }
}
