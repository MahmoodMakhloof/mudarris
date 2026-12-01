/**
 * Test doubles for the push and email senders. The real interfaces (PushSender / EmailSender and
 * their PUSH_SENDER / EMAIL_SENDER tokens) arrive in later 2d tasks; these classes are structurally
 * compatible and are bound by createTestApp once the tokens exist.
 */

export interface FakePushMessage {
  token: string;
  [key: string]: unknown;
}

export interface FakePushResult {
  ok: boolean;
  /** e.g. 'UNREGISTERED', 'UNAVAILABLE' */
  code?: string;
  retryable?: boolean;
  retryAfterMs?: number;
}

export interface FakePushScript {
  result?: FakePushResult;
  delayMs?: number;
  /** Record the message, then throw (simulates a crash between send and ack). */
  throwAfterRecord?: boolean;
}

const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

export class FakePushSender {
  readonly sent: FakePushMessage[] = [];
  private readonly scripts = new Map<string, FakePushScript>();

  /** Scripts the outcome for one token (result, delayMs, throwAfterRecord). */
  setResult(token: string, result: FakePushResult, opts: { delayMs?: number; throwAfterRecord?: boolean } = {}): void {
    this.scripts.set(token, { result, ...opts });
  }

  async send(msg: FakePushMessage): Promise<FakePushResult> {
    this.sent.push(msg);
    const s = this.scripts.get(msg.token);
    if (s?.delayMs) await sleep(s.delayMs);
    if (s?.throwAfterRecord) throw new Error('fake push crash after record');
    return s?.result ?? { ok: true };
  }

  countFor(token: string): number {
    return this.sent.filter((m) => m.token === token).length;
  }

  reset(): void {
    this.sent.length = 0;
    this.scripts.clear();
  }
}

export interface FakeEmail {
  to: string;
  subject: string;
  text: string;
}

export class FakeEmailSender {
  readonly sent: FakeEmail[] = [];
  private readonly pending = new Set<Promise<unknown>>();

  async send(mail: FakeEmail): Promise<void> {
    const p = Promise.resolve().then(() => {
      this.sent.push({ to: mail.to, subject: mail.subject, text: mail.text });
    });
    this.pending.add(p);
    try {
      await p;
    } finally {
      this.pending.delete(p);
    }
  }

  /** Resolves once every send started so far has finished (the request path never awaits send, C12). */
  async settled(): Promise<void> {
    while (this.pending.size > 0) await Promise.allSettled([...this.pending]);
    await new Promise<void>((r) => setImmediate(r));
  }

  reset(): void {
    this.sent.length = 0;
  }
}
