import { Body, Controller, Get, Put, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { parseBody } from '../common/validate';
import { Permission } from '../permissions/permission.enum';
import { AuthenticatedOnly, RequirePermission } from '../permissions/require-permission.decorator';
import { ProfileService, RESERVED_SLUGS } from './profile.service';

const slugSchema = z
  .object({
    slug: z
      .string()
      .regex(/^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$/, 'must be 3-32 lowercase letters, digits or hyphens, not starting or ending with a hyphen')
      .refine((s) => !RESERVED_SLUGS.includes(s), 'this address is reserved'),
  })
  .strict();

@Controller('profile')
export class ProfileController {
  constructor(private readonly profile: ProfileService) {}

  @Get()
  @AuthenticatedOnly()
  get(@Req() req: { user: AccessClaims }) {
    return this.profile.get(req.user.tid);
  }

  @Put('slug')
  @RequirePermission(Permission.ManageSettings)
  setSlug(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    return this.profile.setSlug(req.user, parseBody(slugSchema, body).slug);
  }
}
