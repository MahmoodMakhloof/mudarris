import { Logger } from '@nestjs/common';
import type { EmailMessage } from './email-sender';
import { LogEmailSender } from './log-sender';
import { ResendEmailSender } from './resend-sender';

/** Phase 2d Task 9: email transports. No network: `fetch` is a fake. */
const KEY = 're_secret_key_123';
const FROM = 'مدرِس <no-reply@mudarris.online>';
const LINK = 'https://mudarris.online/reset-password#token=SECRETTOKENabc';
const MSG: EmailMessage = {
  to: 'ahmed@mail.com',
  subject: 'إعادة تعيين كلمة المرور — مدرِس',
  text: `افتح الرابط: ${LINK}`,
  html: `<a href="${LINK}">${LINK}</a>`,
};

type Call = { url: string; init: RequestInit };
function fakeFetch(res: () => Response | Promise<Response>) {
  const calls: Call[] = [];
  const fn = jest.fn(async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), init: init ?? {} });
    return res();
  });
  return { fn: fn as unknown as typeof fetch, calls };
}

describe('ResendEmailSender', () => {
  it('POSTs the exact Resend request (URL, headers, body) with a 10 s timeout', async () => {
    const f = fakeFetch(() => new Response(JSON.stringify({ id: 'em_1' }), { status: 200 }));
    await new ResendEmailSender(KEY, FROM, f.fn).send(MSG);
    expect(f.calls).toHaveLength(1);
    const { url, init } = f.calls[0];
    expect(url).toBe('https://api.resend.com/emails');
    expect(init.method).toBe('POST');
    expect(init.headers).toEqual({ authorization: `Bearer ${KEY}`, 'content-type': 'application/json' });
    expect(JSON.parse(init.body as string)).toEqual({ from: FROM, to: ['ahmed@mail.com'], subject: MSG.subject, text: MSG.text, html: MSG.html });
    expect(init.signal).toBeInstanceOf(AbortSignal);
  });

  it('M6: a 2xx body is cancelled (the connection is released)', async () => {
    const ok = new Response(JSON.stringify({ id: 'em_1' }), { status: 200 });
    await new ResendEmailSender(KEY, FROM, fakeFetch(() => ok).fn).send(MSG);
    expect(ok.bodyUsed).toBe(true);
  });

  it('a non-2xx throws without echoing the API key (even when the response does)', async () => {
    const f = fakeFetch(
      () => new Response(JSON.stringify({ name: 'validation_error', message: `bad key ${KEY}` }), { status: 422 }),
    );
    const err = await new ResendEmailSender(KEY, FROM, f.fn).send(MSG).then(
      () => null,
      (e: unknown) => e as Error,
    );
    expect(err).toBeInstanceOf(Error);
    expect(err!.message).toContain('422');
    expect(err!.message).not.toContain(KEY);
    expect(err!.message).not.toContain('SECRETTOKEN');
  });

  it('a network error throws without the key', async () => {
    const f = fakeFetch(() => Promise.reject(new Error(`connect failed Bearer ${KEY}`)));
    await expect(new ResendEmailSender(KEY, FROM, f.fn).send(MSG)).rejects.toThrow(/resend/i);
    await new ResendEmailSender(KEY, FROM, f.fn).send(MSG).catch((e: Error) => expect(e.message).not.toContain(KEY));
  });
});

describe('LogEmailSender', () => {
  let spies: jest.SpyInstance[];
  beforeEach(() => {
    spies = (['log', 'warn', 'debug', 'verbose', 'error'] as const).map((m) =>
      jest.spyOn(Logger.prototype, m).mockImplementation(() => undefined),
    );
  });
  afterEach(() => spies.forEach((s) => s.mockRestore()));
  const logged = () => spies.flatMap((s) => s.mock.calls.map((c) => c.map(String).join(' '))).join('\n');

  it.each(['production', 'development'])('NODE_ENV=%s: never logs the link, token or body', async (nodeEnv) => {
    await new LogEmailSender(nodeEnv).send(MSG);
    const out = logged();
    expect(out.length).toBeGreaterThan(0);
    expect(out).not.toContain('SECRETTOKEN');
    expect(out).not.toContain('reset-password');
    expect(out).not.toContain(MSG.text);
  });
});
