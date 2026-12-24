import { Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { SettingsModule } from '../settings/settings.module';
import { PublicContactController } from './contact.controller';
import { PublicPageController } from './public-page.controller';
import { PublicPageService } from './public-page.service';

@Module({
  imports: [SettingsModule],
  controllers: [PublicPageController, PublicContactController],
  providers: [PublicPageService, { provide: CLOCK, useValue: () => Date.now() }],
})
export class PublicModule {}
