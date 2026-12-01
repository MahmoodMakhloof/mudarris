import { Controller, Get, Param, Query, Req, UseGuards, UseInterceptors } from '@nestjs/common';
import { SkipThrottle } from '@nestjs/throttler';
import { FamilyAuthenticated } from './family-auth.decorator';
import type { FamilyContext } from './family-auth.guard';
import { FamilyEtagInterceptor } from './family-etag.interceptor';
import { FamilyReadThrottleGuard } from './family-read.throttle';
import { FamilyService } from './family.service';
import { FamilyReadService } from './family-read.service';
import { parseBody } from '../common/validate';
import { z } from 'zod';
import { ParseUuidOr404Pipe } from '../common/uuid';
import { InboxService } from '../notifications/inbox.service';

/** Every route here requires a family device token (class-level guard); add new Family-data routes here. */
// Decorators apply bottom-up: @FamilyAuthenticated (auth guard) is registered before the per-device throttle guard.
@Controller('family')
@UseInterceptors(FamilyEtagInterceptor)
@UseGuards(FamilyReadThrottleGuard)
@SkipThrottle()
@FamilyAuthenticated()
export class FamilyController {
  constructor(
    private readonly family: FamilyService,
    private readonly reads: FamilyReadService,
    private readonly inbox: InboxService,
  ) {}

  @Get('me')
  me(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    return this.family.me(req.family);
  }

  @Get('teacher')
  teacher(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    return this.reads.teacher(req.family);
  }

  @Get('student')
  student(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    return this.reads.student(req.family);
  }

  @Get('home')
  home(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    return req.family.scope === 'parent' ? this.reads.homeParent(req.family, query) : this.reads.homeStudent(req.family, query);
  }

  @Get('attendance')
  attendance(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    return this.reads.attendance(req.family, query);
  }

  @Get('homework')
  homework(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    return this.reads.homework(req.family, query);
  }

  @Get('money')
  money(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    return this.reads.money(req.family, query);
  }

  @Get('exams')
  exams(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    return this.reads.examsList(req.family, query);
  }

  @Get('exams/:examId')
  exam(@Req() req: { family: FamilyContext }, @Param('examId', new ParseUuidOr404Pipe('Exam')) examId: string, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    return this.reads.examDetail(req.family, examId);
  }

  /** In-app notifications for this student and scope, newest first; `?before=<id>&limit=1..50`. */
  @Get('notifications')
  notifications(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    return this.inbox.familyList(req.family, query);
  }

  @Get('notification-preferences')
  notificationPreferences(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    return this.inbox.familyPreferences(req.family);
  }
}
