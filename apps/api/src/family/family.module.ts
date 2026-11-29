import { Module } from '@nestjs/common';
import { FamilyAuthGuard } from './family-auth.guard';
import { FamilyController } from './family.controller';
import { FamilyService } from './family.service';
import { RedeemThrottleGuard } from './redeem-throttle.guard';

@Module({
  controllers: [FamilyController],
  providers: [FamilyService, FamilyAuthGuard, RedeemThrottleGuard],
})
export class FamilyModule {}
