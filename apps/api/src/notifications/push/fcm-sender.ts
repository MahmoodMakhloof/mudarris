import { Logger } from '@nestjs/common';
import { sign } from 'jsonwebtoken';
import type { Clock } from '../../common/clock';
import type { PushMessage, PushResult, PushSender } from './push-sender';

export interface FcmServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

const OAUTH_URL = 'https://oauth2.googleapis.com/token';
const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
const TIMEOUT_MS = 10_000;
/** Refresh the access token this long before Google says it expires. */
const REFRESH_MARGIN_MS = 5 * 60_000;
/** A 401/403/404/SENDER_ID_MISMATCH config error is logged at most once per this window. */
const CONFIG_LOG_EVERY_MS = 60_000;

type Attempt = { kind: 'result'; result: PushResult } | { kind: 'unauthorized'; error: string };

/**
 * FCM HTTP v1 sender. Authenticates with a service-account JWT (RS256) exchanged for an OAuth
 * access token, cached until 5 min before `expires_in`. A 401 drops the cached token once and
 * retries the send with a fresh one. Errors never carry the push token or the key.
 */
export class FcmHttpV1Sender implements PushSender {
  private readonly logger = new Logger('FcmHttpV1Sender');
  private readonly sendUrl: string;
  private cached: { token: string; refreshAt: number } | undefined;
  private inflight: Promise<string> | undefined;
  private lastConfigLog = -Infinity;

  constructor(
    private readonly serviceAccount: FcmServiceAccount,
    private readonly fetchFn: typeof fetch = (...a) => fetch(...a),
    private readonly clock: Clock = () => Date.now(),
  ) {
    this.sendUrl = `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(serviceAccount.project_id)}/messages:send`;
  }

  async send(m: PushMessage): Promise<PushResult> {
    const scrub = (s: string) => scrubToken(s, m.token);
    try {
      let a = await this.attempt(m, scrub);
      if (a.kind === 'unauthorized') {
        this.cached = undefined; // dropped once
        a = await this.attempt(m, scrub);
      }
      if (a.kind === 'unauthorized') {
        this.logConfig(a.error);
        return { ok: false, kind: 'retry', error: a.error };
      }
      return a.result;
    } catch (err) {
      return { ok: false, kind: 'retry', error: scrub(describe(err)) };
    }
  }

  private async attempt(m: PushMessage, scrub: (s: string) => string): Promise<Attempt> {
    const accessToken = await this.accessToken();
    const res = await this.fetchFn(this.sendUrl, {
      method: 'POST',
      headers: { authorization: `Bearer ${accessToken}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        message: {
          token: m.token,
          notification: { title: m.title, body: m.body },
          data: m.data,
          android: {
            priority: 'HIGH',
            ttl: '86400s',
            collapse_key: m.collapseKey,
            notification: { channel_id: m.channelId, tag: m.collapseKey },
          },
        },
      }),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    if (res.status === 200) {
      await res.body?.cancel().catch(() => undefined); // M6: release the connection
      return { kind: 'result', result: { ok: true } };
    }

    const text = await res.text().catch(() => '');
    const { status: code, message, errorCodes } = parseError(text);
    const error = scrub(`fcm ${res.status}${code ? ` ${code}` : ''}${message ? `: ${message}` : ''}`);
    const result = (r: PushResult): Attempt => ({ kind: 'result', result: r });

    // C16: dead ONLY on errorCode UNREGISTERED (or an INVALID_ARGUMENT naming the registration
    // token, below). A SENDER_ID_MISMATCH or a bare 404 means this deploy is misconfigured (wrong
    // project / service account), not that the token is gone: log and retry, never prune.
    if (errorCodes.includes('UNREGISTERED')) return result({ ok: false, kind: 'dead', error });
    if (res.status === 404 || errorCodes.includes('SENDER_ID_MISMATCH')) {
      this.logConfig(error);
      return result({ ok: false, kind: 'retry', error });
    }
    if (res.status === 400 && code === 'INVALID_ARGUMENT') {
      return result({ ok: false, kind: /registration token/i.test(message) ? 'dead' : 'fatal', error });
    }
    if (res.status === 429 || res.status >= 500) {
      const retryAfterMs = parseRetryAfter(res.headers.get('retry-after'), this.clock());
      return result(retryAfterMs === undefined ? { ok: false, kind: 'retry', error } : { ok: false, kind: 'retry', error, retryAfterMs });
    }
    if (res.status === 401) return { kind: 'unauthorized', error };
    if (res.status === 403) {
      this.logConfig(error);
      return result({ ok: false, kind: 'retry', error });
    }
    return result({ ok: false, kind: 'fatal', error });
  }

  private async accessToken(): Promise<string> {
    if (this.cached && this.clock() < this.cached.refreshAt) return this.cached.token;
    this.inflight ??= this.fetchAccessToken().finally(() => {
      this.inflight = undefined;
    });
    return this.inflight;
  }

  private async fetchAccessToken(): Promise<string> {
    const iat = Math.floor(this.clock() / 1000);
    const assertion = sign(
      { iss: this.serviceAccount.client_email, scope: SCOPE, aud: OAUTH_URL, iat, exp: iat + 3600 },
      this.serviceAccount.private_key,
      { algorithm: 'RS256' },
    );
    const res = await this.fetchFn(OAUTH_URL, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    if (!res.ok) {
      const error = `fcm oauth ${res.status}`;
      this.logConfig(error);
      throw new Error(error);
    }
    const body = (await res.json()) as { access_token?: unknown; expires_in?: unknown };
    if (typeof body.access_token !== 'string' || !body.access_token) throw new Error('fcm oauth: no access_token');
    const expiresInMs = (typeof body.expires_in === 'number' && body.expires_in > 0 ? body.expires_in : 3600) * 1000;
    this.cached = { token: body.access_token, refreshAt: this.clock() + expiresInMs - REFRESH_MARGIN_MS };
    return body.access_token;
  }

  private logConfig(error: string): void {
    const now = this.clock();
    if (now - this.lastConfigLog < CONFIG_LOG_EVERY_MS) return;
    this.lastConfigLog = now;
    this.logger.error(`FCM auth/config error (check the service account and FCM API): ${error}`);
  }
}

/** The google.rpc error: status, message and every `details[].errorCode` (FcmError). */
function parseError(text: string): { status: string; message: string; errorCodes: string[] } {
  try {
    const e = (JSON.parse(text) as { error?: { status?: unknown; message?: unknown; details?: unknown } }).error;
    const details = Array.isArray(e?.details) ? (e.details as unknown[]) : [];
    const errorCodes = details
      .map((d) => (d && typeof d === 'object' ? (d as { errorCode?: unknown }).errorCode : undefined))
      .filter((c): c is string => typeof c === 'string');
    return {
      status: typeof e?.status === 'string' ? e.status : '',
      message: typeof e?.message === 'string' ? e.message : '',
      errorCodes,
    };
  } catch {
    return { status: '', message: '', errorCodes: [] };
  }
}

/** `Retry-After` as delta-seconds or an HTTP date; undefined when absent or unparseable. */
export function parseRetryAfter(v: string | null, nowMs: number): number | undefined {
  if (!v) return undefined;
  const t = v.trim();
  if (/^\d+$/.test(t)) return Number(t) * 1000;
  const at = Date.parse(t);
  return Number.isNaN(at) ? undefined : Math.max(0, at - nowMs);
}

function describe(err: unknown): string {
  const e = err as { name?: string; message?: string };
  if (e?.name === 'TimeoutError' || e?.name === 'AbortError') return 'fcm timeout';
  return `fcm network: ${e?.message ?? String(err)}`;
}

/** Removes the push token from a provider error string. */
export function scrubToken(s: string, token: string): string {
  return token ? s.split(token).join('[token]') : s;
}
