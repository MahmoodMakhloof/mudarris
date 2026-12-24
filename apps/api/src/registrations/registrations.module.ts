import { Module } from '@nestjs/common';
import { BillingModule } from '../billing/billing.module';
import { CLOCK } from '../common/clock';
import { ConsentModule } from '../consent/consent.module';
import { NotificationsModule } from '../notifications/notifications.module';
import { StudentsModule } from '../students/students.module';
import { SyncModule } from '../sync/sync.module';
import { PublicRegistrationController } from './public-registration.controller';
import { RegistrationCommands } from './registration.commands';
import { RegistrationsService } from './registrations.service';
import { CloudflareTurnstileVerifier, TURNSTILE_VERIFIER } from './turnstile';

@Module({
  imports: [SyncModule, StudentsModule, NotificationsModule, BillingModule, ConsentModule],
  controllers: [PublicRegistrationController],
  providers: [
    RegistrationsService,
    RegistrationCommands,
    { provide: CLOCK, useValue: () => Date.now() },
    { provide: TURNSTILE_VERIFIER, useClass: CloudflareTurnstileVerifier },
  ],
})
export class RegistrationsModule {}
