import type { PushMessage, PushResult, PushSender } from '../../src/notifications/push/push-sender';

/**
 * Test doubles for the push and email senders. createTestApp binds a fresh FakePushSender to
 * PUSH_SENDER (get it with `app.get(PUSH_SENDER)`); the email fake is bound once EMAIL_SENDER exists.
 */

export interface FakePushScript {
  result?: PushResult;
  delayMs?: number;
  /** Record the message, then throw (simulates a crash between send and ack). */
  throwAfterRecord?: boolean;
}

const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

export class FakePushSender implements PushSender {
  readonly sent: PushMessage[] = [];
  private readonly scripts = new Map<string, FakePushScript>();
  private readonly sequences = new Map<string, PushResult[]>();
  /** Applied to every token without its own script (e.g. a delay for the concurrency test). */
  defaults: FakePushScript = {};

  /** Scripts the outcome for one token (result, delayMs, throwAfterRecord). */
  setResult(token: string, result: PushResult, opts: { delayMs?: number; throwAfterRecord?: boolean } = {}): void {
    this.scripts.set(token, { result, ...opts });
  }

  /** Scripts one token with a sequence of outcomes (consumed in order, then the last one repeats). */
  setResults(token: string, results: PushResult[]): void {
    this.sequences.set(token, [...results]);
  }

  async send(msg: PushMessage): Promise<PushResult> {
    this.sent.push(msg);
    const s = this.scripts.get(msg.token) ?? this.defaults;
    if (s.delayMs) await sleep(s.delayMs);
    if (s.throwAfterRecord) throw new Error('fake push crash after record');
    const seq = this.sequences.get(msg.token);
    if (seq && seq.length > 0) return seq.length > 1 ? seq.shift()! : seq[0];
    return s.result ?? { ok: true };
  }

  countFor(token: string): number {
    return this.sent.filter((m) => m.token === token).length;
  }

  reset(): void {
    this.sent.length = 0;
    this.scripts.clear();
    this.sequences.clear();
    this.defaults = {};
  }
}

export interface FakeEmail {
  to: string;
  subject: string;
  text: string;
}

export class FakeEmailSender {
  /** False: a server that sends no mail yet (EMAIL_PROVIDER=log). */
  delivers = true;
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
    this.delivers = true;
  }
}
