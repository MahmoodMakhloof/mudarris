import { Module } from '@nestjs/common';
import { SyncModule } from '../sync/sync.module';
import { InvoiceLedger } from './invoice-ledger.service';
import { MoneyFeed } from './money.feed';
import { InvoiceCommands } from './invoice.commands';
import { PaymentCommands } from './payment.commands';
import { AdjustmentCommands } from './adjustment.commands';
import { CalendarCommands } from './calendar.commands';
import { CreditCommands } from './credit.commands';
import { MoneyHooks } from './money.hooks';
import { Repricer } from './repricer';

@Module({
  imports: [SyncModule],
  providers: [InvoiceLedger, Repricer, MoneyFeed, PaymentCommands, InvoiceCommands, AdjustmentCommands, CalendarCommands, CreditCommands, MoneyHooks],
  exports: [InvoiceLedger],
})
export class MoneyModule {}
