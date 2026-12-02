import { Module } from '@nestjs/common';
import { SettingsModule } from '../settings/settings.module';
import { PublicPageController } from './public-page.controller';
import { PublicPageService } from './public-page.service';

@Module({
  imports: [SettingsModule],
  controllers: [PublicPageController],
  providers: [PublicPageService],
})
export class PublicModule {}
