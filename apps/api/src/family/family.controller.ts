import { Controller, Get, Req } from '@nestjs/common';
import { FamilyAuthenticated } from './family-auth.decorator';
import type { FamilyContext } from './family-auth.guard';
import { FamilyService } from './family.service';

/** Every route here requires a family device token (class-level guard); add new Family-data routes here. */
@Controller('family')
@FamilyAuthenticated()
export class FamilyController {
  constructor(private readonly family: FamilyService) {}

  @Get('me')
  me(@Req() req: { family: FamilyContext }) {
    return this.family.me(req.family);
  }
}
