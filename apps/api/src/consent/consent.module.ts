import { Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { ConsentController, PublicConsentController } from './consent.controller';
import { ConsentService } from './consent.service';

@Module({
  controllers: [ConsentController, PublicConsentController],
  providers: [ConsentService, { provide: CLOCK, useValue: () => Date.now() }],
  exports: [ConsentService],
})
export class ConsentModule {}
