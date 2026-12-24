import { Module } from '@nestjs/common';
import { CLOCK } from '../common/clock';
import { SyncModule } from '../sync/sync.module';
import { InvoiceLedger } from './invoice-ledger.service';
import { MoneyFeed } from './money.feed';
import { InvoiceCommands } from './invoice.commands';
import { PaymentCommands } from './payment.commands';
import { AdjustmentCommands } from './adjustment.commands';
import { CalendarCommands } from './calendar.commands';
import { CreditCommands } from './credit.commands';
import { ExpenseCommands } from './expense.commands';
import { ExtraCommands } from './extra.commands';
import { OnboardingModule } from '../billing/onboarding.module';
import { MoneyHooks } from './money.hooks';
import { Repricer } from './repricer';
import { InvoiceJob } from './invoice-job';
import { InvoiceScheduler } from './invoice-scheduler';
import { ReportsController } from './reports.controller';
import { ReportsService } from './reports.service';

@Module({
  imports: [SyncModule, OnboardingModule],
  controllers: [ReportsController],
  providers: [InvoiceLedger, Repricer, MoneyFeed, PaymentCommands, InvoiceCommands, AdjustmentCommands, CalendarCommands, CreditCommands, ExpenseCommands, ExtraCommands, MoneyHooks, InvoiceJob, InvoiceScheduler, ReportsService, { provide: CLOCK, useValue: () => Date.now() }],
  exports: [InvoiceLedger, InvoiceJob],
})
export class MoneyModule {}
