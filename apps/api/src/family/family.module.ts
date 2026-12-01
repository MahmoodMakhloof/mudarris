import { Module } from '@nestjs/common';
import { EmptyExamsSource, FAMILY_EXAMS_SOURCE } from './exams.source';
import { FamilyAuthGuard } from './family-auth.guard';
import { CLOCK } from '../common/clock';
import { FamilyEtagInterceptor } from './family-etag.interceptor';
import { FamilyReadService } from './family-read.service';
import { FamilyReadThrottleGuard } from './family-read.throttle';
import { FamilyController } from './family.controller';
import { FamilyRedeemController } from './family-redeem.controller';
import { FamilyService } from './family.service';
import { RedeemThrottleGuard } from './redeem-throttle.guard';

@Module({
  controllers: [FamilyRedeemController, FamilyController],
  providers: [FamilyService, FamilyReadService, FamilyAuthGuard, FamilyReadThrottleGuard, FamilyEtagInterceptor, RedeemThrottleGuard, { provide: FAMILY_EXAMS_SOURCE, useClass: EmptyExamsSource }, { provide: CLOCK, useValue: () => Date.now() }],
})
export class FamilyModule {}
