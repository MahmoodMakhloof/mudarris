import { Body, Controller, Get, Param, Post, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../auth/tokens';
import { parseBody } from '../common/validate';
import { Permission } from '../permissions/permission.enum';
import { RequirePermission } from '../permissions/require-permission.decorator';
import { StudentsService } from './students.service';

const createSchema = z.object({ name: z.string().trim().min(1).max(200) });

@Controller('students')
export class StudentsController {
  constructor(private readonly students: StudentsService) {}

  @Post()
  @RequirePermission(Permission.EditStudents)
  create(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    return this.students.create(req.user.tid, parseBody(createSchema, body).name);
  }

  @Get()
  @RequirePermission(Permission.ViewStudents)
  list(@Req() req: { user: AccessClaims }) {
    return this.students.list(req.user.tid);
  }

  @Get(':id')
  @RequirePermission(Permission.ViewStudents)
  get(@Req() req: { user: AccessClaims }, @Param('id') id: string) {
    return this.students.get(req.user.tid, id);
  }
}
