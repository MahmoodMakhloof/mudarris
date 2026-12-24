import { Logger } from '@nestjs/common';
import type { EmailMessage, EmailSender } from './email-sender';

/** Masks a recipient to its first character and domain (`a***@mail.com`): enough to correlate, not PII. */
export const maskEmail = (to: string) => {
  const at = to.lastIndexOf('@');
  return at > 0 ? `${to[0]}***${to.slice(at)}` : '***';
};

/**
 * EMAIL_PROVIDER=log: logs that an email would have gone out (masked recipient and subject only) and
 * reports success. It never logs the body, a link or a token, in any NODE_ENV: a reset link is a
 * credential, and log sinks are not a safe place for one.
 */
export class LogEmailSender implements EmailSender {
  readonly delivers = false;
  private readonly logger = new Logger('LogEmailSender');

  constructor(private readonly nodeEnv?: string) {}

  send(m: EmailMessage): Promise<void> {
    this.logger.log(`email (log provider${this.nodeEnv === 'production' ? ', not delivered' : ''}): to=${maskEmail(m.to)} subject=${m.subject}`);
    return Promise.resolve();
  }
}
