import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { InvoiceLedger } from './invoice-ledger.service';
import { MoneyFeed } from './money.feed';
import { PaymentCommands } from './payment.commands';

@Module({
  imports: [SyncModule],
  providers: [InvoiceLedger, MoneyFeed, PaymentCommands],
  exports: [InvoiceLedger],
})
export class MoneyModule {}
