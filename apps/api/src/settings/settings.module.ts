import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { LinksCommands } from './links.commands';
import { ProfileCommands } from './profile.commands';
import { ProfileController } from './profile.controller';
import { ProfileService } from './profile.service';

@Module({
  imports: [SyncModule],
  controllers: [ProfileController],
  providers: [ProfileService, ProfileCommands, LinksCommands],
  exports: [ProfileService],
})
export class SettingsModule {}
