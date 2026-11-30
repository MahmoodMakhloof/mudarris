import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { InvoiceLedger } from './invoice-ledger.service';
import { MoneyFeed } from './money.feed';
import { InvoiceCommands } from './invoice.commands';
import { PaymentCommands } from './payment.commands';

@Module({
  imports: [SyncModule],
  providers: [InvoiceLedger, MoneyFeed, PaymentCommands, InvoiceCommands],
  exports: [InvoiceLedger],
})
export class MoneyModule {}
