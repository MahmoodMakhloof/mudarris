import { Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { SettingsModule } from '../settings/settings.module';
import { PublicPageController } from './public-page.controller';
import { PublicPageService } from './public-page.service';

@Module({
  imports: [SettingsModule],
  controllers: [PublicPageController],
  providers: [PublicPageService, { provide: CLOCK, useValue: () => Date.now() }],
})
export class PublicModule {}
