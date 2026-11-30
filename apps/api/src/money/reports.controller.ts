import { Controller, Get, Query, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { zMonth } from '../common/dates';
import { parseBody } from '../common/validate';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { ReportsService } from './reports.service';

const querySchema = z.object({ month: zMonth });

@Controller('reports')
export class ReportsController {
  constructor(private readonly reports: ReportsService) {}

  @Get('money')
  @RequirePermission(Permission.ViewReports)
  money(@Req() req: { user: AccessClaims }, @Query() query: unknown) {
    return this.reports.month(req.user, parseBody(querySchema, query).month);
  }
}
