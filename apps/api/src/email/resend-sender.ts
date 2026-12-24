import type { EmailMessage, EmailSender } from './email-sender';

const RESEND_URL = 'https://api.resend.com/emails';
const TIMEOUT_MS = 10_000;

/**
 * Resend HTTP API sender. Errors carry the HTTP status and Resend's error name only: never the
 * API key, the recipient's message body, or anything the response echoes back verbatim.
 */
export class ResendEmailSender implements EmailSender {
  readonly delivers = true;

  constructor(
    private readonly apiKey: string,
    private readonly from: string,
    private readonly fetchFn: typeof fetch = (...a) => fetch(...a),
  ) {}

  async send(m: EmailMessage): Promise<void> {
    let res: Response;
    try {
      res = await this.fetchFn(RESEND_URL, {
        method: 'POST',
        headers: { authorization: `Bearer ${this.apiKey}`, 'content-type': 'application/json' },
        body: JSON.stringify({ from: this.from, to: [m.to], subject: m.subject, text: m.text, html: m.html }),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
    } catch (err) {
      const name = err instanceof Error ? err.name : 'Error';
      // No `cause` on purpose: the original error is not ours to vouch for (it could echo request details).
      // eslint-disable-next-line preserve-caught-error
      throw new Error(`resend send failed: ${name}`);
    }
    if (res.ok) {
      await res.body?.cancel().catch(() => undefined); // M6: release the connection
      return;
    }
    let errName = '';
    try {
      const body = (await res.json()) as { name?: unknown };
      if (typeof body.name === 'string' && /^[a-z_]{1,64}$/.test(body.name)) errName = ` ${body.name}`;
    } catch {
      // Not JSON: the status alone is enough.
    }
    throw new Error(`resend send failed: HTTP ${res.status}${errName}`);
  }
}
