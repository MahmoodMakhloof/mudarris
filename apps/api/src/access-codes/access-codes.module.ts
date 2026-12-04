import { Module } from '@nestjs/common';
import { OnboardingModule } from '../billing/onboarding.module';
import { AccessCodesController } from './access-codes.controller';
import { AccessCodesService } from './access-codes.service';

@Module({ imports: [OnboardingModule], controllers: [AccessCodesController], providers: [AccessCodesService], exports: [AccessCodesService] })
export class AccessCodesModule {}
