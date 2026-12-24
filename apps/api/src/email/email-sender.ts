/** Email transport. Bound to ResendEmailSender (EMAIL_PROVIDER=resend) or LogEmailSender; tests bind FakeEmailSender. */
export const EMAIL_SENDER = Symbol('EMAIL_SENDER');

export interface EmailMessage {
  to: string;
  subject: string;
  text: string;
  html: string;
}

export interface EmailSender {
  /** False when nothing reaches anybody (the log sender): whoever waits for a mail is told so instead. */
  readonly delivers: boolean;
  /** Throws on failure. Implementations never put the API key or the message body in an error or a log line. */
  send(m: EmailMessage): Promise<void>;
}
