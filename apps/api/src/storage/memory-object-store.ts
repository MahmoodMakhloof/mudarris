import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import type { ObjectStore } from './object-store';

const HOST = 'http://memory-store.invalid/';

type FetchResult = { status: 200 | 403 | 404 | 413; code?: 'expired' | 'signature' | 'length'; body?: Buffer };

/** In-process object store for tests and dev. URLs are HMAC-signed with a per-process random key. */
export class MemoryObjectStore implements ObjectStore {
  private readonly objects = new Map<string, { body: Buffer; contentType: string }>();
  private readonly hmacKey = randomBytes(32);

  constructor(private readonly clock: () => number) {}

  async put(key: string, body: Buffer, contentType: string): Promise<void> {
    this.objects.set(key, { body: Buffer.from(body), contentType });
  }

  async head(key: string): Promise<{ bytes: number; contentType: string } | null> {
    const o = this.objects.get(key);
    return o ? { bytes: o.body.length, contentType: o.contentType } : null;
  }

  async get(key: string): Promise<{ body: Buffer; contentType: string } | null> {
    const o = this.objects.get(key);
    return o ? { body: Buffer.from(o.body), contentType: o.contentType } : null;
  }

  async delete(key: string): Promise<void> {
    this.objects.delete(key);
  }

  async *list(prefix: string): AsyncIterable<string> {
    for (const key of [...this.objects.keys()].sort()) if (key.startsWith(prefix)) yield key;
  }

  async presignGet(key: string, ttlSeconds: number, signedAt?: Date) {
    const e = Math.floor((signedAt ? signedAt.getTime() : this.clock()) / 1000) + ttlSeconds;
    return { url: this.sign('GET', key, e, '', ''), expiresAt: new Date(e * 1000) };
  }

  async presignPut(key: string, ttlSeconds: number, contentType: string, bytes: number) {
    const e = Math.floor(this.clock() / 1000) + ttlSeconds;
    return {
      url: this.sign('PUT', key, e, String(bytes), contentType),
      expiresAt: new Date(e * 1000),
      headers: { 'Content-Type': contentType },
    };
  }

  /** Stands in for the HTTP request a client would make to a signed URL. */
  async fetch(
    url: string,
    init: { method: 'GET' | 'PUT'; body?: Buffer; headers?: Record<string, string> },
  ): Promise<FetchResult> {
    let u: URL;
    try {
      u = new URL(url);
    } catch {
      return { status: 403, code: 'signature' };
    }
    const key = decodeURIComponent(u.pathname.slice(1));
    const m = u.searchParams.get('m') ?? '';
    const eRaw = u.searchParams.get('e') ?? '';
    const l = u.searchParams.get('l') ?? '';
    const t = u.searchParams.get('t') ?? '';
    const s = u.searchParams.get('s') ?? '';
    const expected = this.mac(m, key, eRaw, l, t);
    const given = Buffer.from(s, 'hex');
    const sigOk = given.length === expected.length && timingSafeEqual(given, expected) && m === init.method;
    if (!sigOk) return { status: 403, code: 'signature' };
    if (this.clock() > Number(eRaw) * 1000) return { status: 403, code: 'expired' };
    if (m === 'PUT') {
      const body = init.body ?? Buffer.alloc(0);
      if (String(body.length) !== l) return { status: 413, code: 'length' };
      const ct = init.headers?.['Content-Type'] ?? init.headers?.['content-type'];
      if (ct !== undefined && ct !== t) return { status: 403, code: 'signature' };
      await this.put(key, body, t);
      return { status: 200 };
    }
    const o = this.objects.get(key);
    return o ? { status: 200, body: o.body } : { status: 404 };
  }

  private mac(m: string, key: string, e: string, l: string, t: string): Buffer {
    return createHmac('sha256', this.hmacKey).update([m, key, e, l, t].join('|')).digest();
  }

  private sign(m: 'GET' | 'PUT', key: string, e: number, l: string, t: string): string {
    const s = this.mac(m, key, String(e), l, t).toString('hex');
    const q = new URLSearchParams({ m, e: String(e), l, t, s });
    return `${HOST}${key}?${q.toString()}`;
  }
}
