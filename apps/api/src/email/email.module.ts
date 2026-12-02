import { Logger, Module } from '@nestjs/common';
import { ENV, type Env } from '../config/env.module';
import { EMAIL_SENDER, type EmailSender } from './email-sender';
import { LogEmailSender } from './log-sender';
import { ResendEmailSender } from './resend-sender';

/** EMAIL_PROVIDER=resend -> Resend HTTP API (env validation guarantees the key); else the log sender. */
function emailSenderFactory(env: Env): EmailSender {
  if (env.EMAIL_PROVIDER === 'resend') return new ResendEmailSender(env.RESEND_API_KEY!, env.EMAIL_FROM);
  if (env.NODE_ENV === 'production') {
    new Logger('EmailModule').warn('EMAIL_PROVIDER=log in production: emails are logged (without body), not delivered');
  }
  return new LogEmailSender(env.NODE_ENV);
}

@Module({
  providers: [{ provide: EMAIL_SENDER, inject: [ENV], useFactory: emailSenderFactory }],
  exports: [EMAIL_SENDER],
})
export class EmailModule {}
