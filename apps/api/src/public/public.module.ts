import { Module } from '@nestjs/common';
import { SettingsModule } from '../settings/settings.module';
import { PublicPageController } from './public-page.controller';

@Module({
  imports: [SettingsModule],
  controllers: [PublicPageController],
})
export class PublicModule {}
