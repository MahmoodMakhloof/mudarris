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
import { ReferralService } from '../billing/referral.service';
import { apiError } from '../common/api-error';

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
    private readonly referral: ReferralService,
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

  @Get('classes')
  classes(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    return this.reads.classes(req.family, query);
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

  /**
   * «ادعُ مدرس تاني»: share text and join link carrying the inviting teacher's public family invite code.
   * The payload holds no student, device, access-code or name data.
   */
  @Get('invite-link')
  async inviteLink(@Req() req: { family: FamilyContext }, @Query() query: unknown) {
    parseBody(z.object({}).strict(), query);
    // Parent scope only (a student-scope device must not see the share link, even though it is a public code).
    if (req.family.scope !== 'parent') throw apiError(403, 'forbidden_scope', 'Not available for this access code');
    const invite = await this.referral.familyInvite(req.family.tenantId);
    if (!invite) throw apiError(404, 'not_found', 'Invite link not available');
    return invite;
  }
}
