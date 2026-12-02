import { generateKeyPairSync } from 'node:crypto';
import { Logger } from '@nestjs/common';
import { verify } from 'jsonwebtoken';
import { FcmHttpV1Sender } from './fcm-sender';
import type { PushMessage } from './push-sender';

/** Phase 2d Task 5: FCM HTTP v1 sender. No network: `fetch` is a fake. */
const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
const SA = {
  project_id: 'proj-1',
  client_email: 'push@proj-1.iam.gserviceaccount.com',
  private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }).toString(),
};
const TOKEN = 'device-token-secret-abc';
const MSG: PushMessage = {
  token: TOKEN,
  title: 'تسجيل حضور',
  body: 'تم تسجيل الحضور',
  data: { notificationId: 'n-1', kind: 'attendance_present', tenantId: 't-1' },
  channelId: 'school',
  collapseKey: 'n-1',
};
const OAUTH = 'https://oauth2.googleapis.com/token';
const SEND = 'https://fcm.googleapis.com/v1/projects/proj-1/messages:send';

type Call = { url: string; init: RequestInit };
const json = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
const fcmError = (status: number, code: string, message: string, details: unknown[] = []) =>
  json(status, { error: { code: status, message, status: code, details } });

/** A fake fetch: OAuth always answers with a fresh token; FCM answers from `sends` in order (then 200). */
function fakeFetch(sends: Array<Response | Error | (() => Response | Promise<Response>)> = []) {
  const calls: Call[] = [];
  let n = 0;
  const fn = jest.fn(async (url: string | URL | Request, init?: RequestInit) => {
    const u = String(url);
    calls.push({ url: u, init: init ?? {} });
    if (u === OAUTH) {
      n++;
      return json(200, { access_token: `at-${n}`, expires_in: 3600, token_type: 'Bearer' });
    }
    const next = sends.shift();
    if (next === undefined) return json(200, { name: 'projects/proj-1/messages/1' });
    if (next instanceof Error) throw next;
    return typeof next === 'function' ? next() : next;
  });
  return { fn: fn as unknown as typeof fetch, calls };
}

describe('FcmHttpV1Sender', () => {
  let now: number;
  const clock = () => now;
  let logError: jest.SpyInstance;
  beforeEach(() => {
    now = Date.parse('2026-12-01T10:00:00Z');
    logError = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
  });
  afterEach(() => logError.mockRestore());

  it('a 401/403 config error is logged at most once per minute, without the token', async () => {
    const f = fakeFetch([0, 1, 2].map(() => fcmError(403, 'PERMISSION_DENIED', `denied for ${TOKEN}`)));
    const s = new FcmHttpV1Sender(SA, f.fn, clock);
    await s.send(MSG);
    now += 30_000;
    await s.send(MSG);
    expect(logError).toHaveBeenCalledTimes(1);
    expect(String(logError.mock.calls[0][0])).not.toContain(TOKEN);
    now += 31_000;
    await s.send(MSG);
    expect(logError).toHaveBeenCalledTimes(2);
  });

  it('OAuth: an RS256 JWT with the exact claims, verified by the public key, exchanged as a jwt-bearer grant', async () => {
    const f = fakeFetch();
    const s = new FcmHttpV1Sender(SA, f.fn, clock);
    expect(await s.send(MSG)).toEqual({ ok: true });

    const oauth = f.calls.find((c) => c.url === OAUTH)!;
    expect(oauth.init.method).toBe('POST');
    const form = new URLSearchParams(String(oauth.init.body));
    expect(form.get('grant_type')).toBe('urn:ietf:params:oauth:grant-type:jwt-bearer');
    const claims = verify(form.get('assertion')!, publicKey.export({ type: 'spki', format: 'pem' }).toString(), {
      algorithms: ['RS256'],
      clockTimestamp: Math.floor(now / 1000),
    }) as Record<string, unknown>;
    const iat = Math.floor(now / 1000);
    expect(claims).toEqual({
      iss: SA.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat,
      exp: iat + 3600,
    });

    const send = f.calls.find((c) => c.url === SEND)!;
    expect((send.init.headers as Record<string, string>).authorization).toBe('Bearer at-1');
  });

  it('caches the access token across sends, and refreshes it 5 min before expires_in', async () => {
    const f = fakeFetch();
    const s = new FcmHttpV1Sender(SA, f.fn, clock);
    await s.send(MSG);
    await s.send(MSG);
    expect(f.calls.filter((c) => c.url === OAUTH)).toHaveLength(1);

    now += (3600 - 300 - 1) * 1000; // still inside the cache window
    await s.send(MSG);
    expect(f.calls.filter((c) => c.url === OAUTH)).toHaveLength(1);

    now += 2000; // past expires_in - 5 min
    await s.send(MSG);
    expect(f.calls.filter((c) => c.url === OAUTH)).toHaveLength(2);
    const last = f.calls.filter((c) => c.url === SEND).at(-1)!;
    expect((last.init.headers as Record<string, string>).authorization).toBe('Bearer at-2');
  });

  it('sends the exact message body with a timeout signal', async () => {
    const f = fakeFetch();
    await new FcmHttpV1Sender(SA, f.fn, clock).send({ ...MSG, data: { ...MSG.data, studentId: 's-1', audience: 'parent' }, channelId: 'money' });
    const send = f.calls.find((c) => c.url === SEND)!;
    expect(send.init.method).toBe('POST');
    expect((send.init.headers as Record<string, string>)['content-type']).toBe('application/json');
    expect(send.init.signal).toBeInstanceOf(AbortSignal);
    expect(JSON.parse(String(send.init.body))).toEqual({
      message: {
        token: TOKEN,
        notification: { title: MSG.title, body: MSG.body },
        data: { notificationId: 'n-1', kind: 'attendance_present', tenantId: 't-1', studentId: 's-1', audience: 'parent' },
        android: {
          priority: 'HIGH',
          ttl: '86400s',
          collapse_key: 'n-1',
          notification: { channel_id: 'money', tag: 'n-1' },
        },
      },
    });
  });

  describe('classification', () => {
    const run = async (r: Response | Error) => {
      const f = fakeFetch([r]);
      const res = await new FcmHttpV1Sender(SA, f.fn, clock).send(MSG);
      if (!res.ok) expect(res.error).not.toContain(TOKEN);
      return res;
    };

    it('200 -> ok', async () => {
      expect(await run(json(200, { name: 'x' }))).toEqual({ ok: true });
    });
    it('M6: a 200 body is cancelled (the connection is released)', async () => {
      const ok = json(200, { name: 'x' });
      expect(await run(ok)).toEqual({ ok: true });
      expect(ok.bodyUsed).toBe(true);
    });
    it('C16: a bare 404 (no UNREGISTERED errorCode) -> retry, logged as a config error', async () => {
      expect(await run(fcmError(404, 'NOT_FOUND', 'Requested entity was not found.'))).toMatchObject({ ok: false, kind: 'retry' });
      expect(logError).toHaveBeenCalledTimes(1);
    });
    it('C16: 404 with errorCode UNREGISTERED -> dead', async () => {
      const r = fcmError(404, 'NOT_FOUND', 'Requested entity was not found.', [
        { '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode: 'UNREGISTERED' },
      ]);
      expect(await run(r)).toMatchObject({ ok: false, kind: 'dead' });
      expect(logError).not.toHaveBeenCalled();
    });
    it('a body with errorCode UNREGISTERED -> dead', async () => {
      const r = fcmError(400, 'FAILED_PRECONDITION', 'gone', [{ '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode: 'UNREGISTERED' }]);
      expect(await run(r)).toMatchObject({ ok: false, kind: 'dead' });
    });
    it('C16: the word UNREGISTERED only in the message (not the errorCode) is not dead', async () => {
      expect(await run(fcmError(500, 'INTERNAL', 'not UNREGISTERED, just broken'))).toMatchObject({ ok: false, kind: 'retry' });
    });
    it('C16: 403 SENDER_ID_MISMATCH -> retry (a config error, never dead), logged', async () => {
      const r = fcmError(403, 'PERMISSION_DENIED', 'SenderId mismatch', [{ errorCode: 'SENDER_ID_MISMATCH' }]);
      expect(await run(r)).toMatchObject({ ok: false, kind: 'retry' });
      expect(logError).toHaveBeenCalledTimes(1);
    });
    it('400 INVALID_ARGUMENT about the registration token -> dead (and the token is not echoed)', async () => {
      const r = fcmError(400, 'INVALID_ARGUMENT', `The registration token is not a valid FCM registration token: ${TOKEN}`);
      expect(await run(r)).toMatchObject({ ok: false, kind: 'dead' });
    });
    it('400 INVALID_ARGUMENT otherwise -> fatal', async () => {
      const r = fcmError(400, 'INVALID_ARGUMENT', 'Invalid value at message.android.ttl');
      expect(await run(r)).toMatchObject({ ok: false, kind: 'fatal' });
    });
    it('429 with Retry-After: 120 -> retry 120000 ms', async () => {
      const r = fcmError(429, 'RESOURCE_EXHAUSTED', 'quota', []);
      const res = new Response(await r.text(), { status: 429, headers: { 'Retry-After': '120' } });
      expect(await run(res)).toEqual({ ok: false, kind: 'retry', error: expect.any(String), retryAfterMs: 120_000 });
    });
    it('500 -> retry', async () => {
      expect(await run(fcmError(500, 'INTERNAL', 'internal'))).toMatchObject({ ok: false, kind: 'retry' });
    });
    it('503 with an HTTP-date Retry-After -> retry with the delta', async () => {
      const at = new Date(now + 90_000).toUTCString();
      const res = new Response('unavailable', { status: 503, headers: { 'Retry-After': at } });
      expect(await run(res)).toMatchObject({ ok: false, kind: 'retry', retryAfterMs: 90_000 });
    });
    it('a network error -> retry', async () => {
      expect(await run(new TypeError('fetch failed'))).toMatchObject({ ok: false, kind: 'retry' });
    });
    it('a timeout -> retry', async () => {
      const t = new DOMException('The operation was aborted due to timeout', 'TimeoutError');
      expect(await run(t)).toMatchObject({ ok: false, kind: 'retry' });
    });
    it('403 otherwise -> retry (config problem)', async () => {
      expect(await run(fcmError(403, 'PERMISSION_DENIED', 'denied'))).toMatchObject({ ok: false, kind: 'retry' });
    });
    it('401 -> the cached token is dropped once and the send retried; a second 401 -> retry', async () => {
      const f = fakeFetch([fcmError(401, 'UNAUTHENTICATED', 'expired'), fcmError(401, 'UNAUTHENTICATED', 'expired')]);
      const res = await new FcmHttpV1Sender(SA, f.fn, clock).send(MSG);
      expect(res).toMatchObject({ ok: false, kind: 'retry' });
      expect(f.calls.filter((c) => c.url === OAUTH)).toHaveLength(2);
      expect(f.calls.filter((c) => c.url === SEND)).toHaveLength(2);
    });
    it('401 then 200 after the refresh -> ok', async () => {
      const f = fakeFetch([fcmError(401, 'UNAUTHENTICATED', 'expired')]);
      expect(await new FcmHttpV1Sender(SA, f.fn, clock).send(MSG)).toEqual({ ok: true });
      const sends = f.calls.filter((c) => c.url === SEND);
      expect((sends[1].init.headers as Record<string, string>).authorization).toBe('Bearer at-2');
    });
    it('an OAuth failure -> retry', async () => {
      const fn = jest.fn(async () => json(400, { error: 'invalid_grant' })) as unknown as typeof fetch;
      expect(await new FcmHttpV1Sender(SA, fn, clock).send(MSG)).toMatchObject({ ok: false, kind: 'retry' });
    });
  });
});
