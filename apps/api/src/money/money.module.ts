import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { InvoiceLedger } from './invoice-ledger.service';
import { MoneyFeed } from './money.feed';

@Module({
  imports: [SyncModule],
  providers: [InvoiceLedger, MoneyFeed],
  exports: [InvoiceLedger],
})
export class MoneyModule {}
