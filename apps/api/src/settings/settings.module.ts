import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { LinksCommands } from './links.commands';
import { ProfileMediaController } from './profile-media.controller';
import { ProfileMediaService } from './profile-media.service';
import { ProfileCommands } from './profile.commands';
import { ProfileController } from './profile.controller';
import { ProfileService } from './profile.service';

@Module({
  imports: [SyncModule],
  controllers: [ProfileController, ProfileMediaController],
  providers: [ProfileService, ProfileMediaService, ProfileCommands, LinksCommands],
  exports: [ProfileService, ProfileMediaService],
})
export class SettingsModule {}
