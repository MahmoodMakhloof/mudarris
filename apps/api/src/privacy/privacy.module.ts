import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { AccountController } from './account.controller';
import { EraseCommands } from './erase.commands';
import { ErasedFilesJob } from './erased-files.job';

/** What the data law asks for: a copy of one's data, and its erasure. */
@Module({
  imports: [SyncModule],
  controllers: [AccountController],
  providers: [EraseCommands, ErasedFilesJob],
  exports: [ErasedFilesJob],
})
export class PrivacyModule {}
