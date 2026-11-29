import { Controller, Get, Query, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { parseBody } from '../common/validate';
import { AuthenticatedOnly } from '../permissions/require-permission.decorator';
import { ChangesService } from './changes.service';

const int = (min: number, max: number) =>
  z
    .string()
    .regex(/^\d{1,15}$/, 'must be a non-negative integer')
    .transform(Number)
    .pipe(z.number().int().min(min).max(max));

const querySchema = z.object({
  after: int(0, Number.MAX_SAFE_INTEGER).default(0),
  limit: int(1, 1000).default(500),
});

@Controller('sync')
export class ChangesController {
  constructor(private readonly changes: ChangesService) {}

  @Get('changes')
  @AuthenticatedOnly()
  get(@Req() req: { user: AccessClaims }, @Query() query: unknown) {
    const q = parseBody(querySchema, query);
    return this.changes.changes(req.user, q.after, q.limit);
  }
}
