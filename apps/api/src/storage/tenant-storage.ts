import { Inject, Injectable } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { OBJECT_STORE, TTL, UPLOAD_TYPES, type ObjectStore } from './object-store';

const SEGMENT = /^[0-9a-f-]{36}$|^(questions|essays)-[0-9a-f]{64}\.json$|^(logo|cover)-[0-9a-f]{64}$/;

/** A fixed signing time and lifetime for a signed GET (see stableGetWindow). */
export interface GetWindow {
  signedAt: Date;
  ttlSeconds: number;
}

/** Width of a stable-URL bucket. */
export const STABLE_URL_BUCKET_MS = 3_600_000;

/**
 * R1: signed GETs inside ETag'd family bodies must not change on every request (the ETag is a body
 * hash). Sign at the start of the current hour and keep the URL valid for the hour plus TTL.get, so
 * every read inside the bucket returns the identical URL and it stays valid at least TTL.get (300 s)
 * after any read. At the top of the hour the URL (and the ETag) changes once.
 */
export function stableGetWindow(nowMs: number): GetWindow {
  const start = Math.floor(nowMs / STABLE_URL_BUCKET_MS) * STABLE_URL_BUCKET_MS;
  return { signedAt: new Date(start), ttlSeconds: STABLE_URL_BUCKET_MS / 1000 + TTL.get };
}

/** Tenant-prefixed keys and signed URLs. A bad key is a programming error, never client input. */
@Injectable()
export class TenantStorage {
  constructor(@Inject(OBJECT_STORE) private readonly store: ObjectStore) {}

  bankImageKey(tenantId: string, imageId: string): string {
    return this.build(tenantId, ['qbank', imageId]);
  }

  examFileKey(tenantId: string, examId: string, file: 'questions' | 'essays', sha256: string): string {
    return this.build(tenantId, ['exams', examId, `${file}-${sha256}.json`]);
  }

  answerPhotoKey(tenantId: string, examId: string, studentId: string, photoId: string): string {
    return this.build(tenantId, ['exams', examId, 'answers', studentId, photoId]);
  }

  /** Teacher page media (content-addressed): t/<tid>/brand/<kind>-<sha256>. */
  brandKey(tenantId: string, kind: 'logo' | 'cover', sha256: string): string {
    return this.build(tenantId, ['brand', `${kind}-${sha256}`]);
  }

  /** Writes the object (no head check: the caller stores sniffed bytes it just hashed). */
  async put(tenantId: string, key: string, body: Buffer, contentType: string): Promise<void> {
    this.assertKey(tenantId, key);
    await this.store.put(key, body, contentType);
  }

  async get(tenantId: string, key: string): Promise<{ body: Buffer; contentType: string } | null> {
    this.assertKey(tenantId, key);
    return this.store.get(key);
  }

  async delete(tenantId: string, key: string): Promise<void> {
    this.assertKey(tenantId, key);
    await this.store.delete(key);
  }

  /** Removes the photos a student handed in, in every exam. Returns how many there were. */
  eraseStudent(tenantId: string, studentId: string): Promise<number> {
    if (!SEGMENT.test(studentId)) throw new Error('not a student id');
    return this.eraseWhere(tenantId, 'exams/', (key) => key.includes(`/answers/${studentId}/`));
  }

  /** Removes everything a teacher has stored. Returns how many files there were. */
  eraseTenant(tenantId: string): Promise<number> {
    return this.eraseWhere(tenantId, '', () => true);
  }

  private async eraseWhere(tenantId: string, under: string, which: (key: string) => boolean): Promise<number> {
    const prefix = `t/${tenantId}/`;
    if (!SEGMENT.test(tenantId)) throw new Error('storage key outside tenant prefix');
    let n = 0;
    for await (const key of this.store.list(prefix + under)) {
      // The bucket was asked for this teacher's files only; a bucket that answers with more must not cost anybody theirs.
      if (!key.startsWith(prefix) || !which(key)) continue;
      await this.store.delete(key);
      n++;
    }
    return n;
  }

  /** A signed GET valid TTL.get from now, or for `window` (a fixed signing time: the identical URL on every call). */
  async getUrl(tenantId: string, key: string, window?: GetWindow): Promise<{ url: string; expiresAt: string }> {
    this.assertKey(tenantId, key);
    const r = window ? await this.store.presignGet(key, window.ttlSeconds, window.signedAt) : await this.store.presignGet(key, TTL.get);
    return { url: r.url, expiresAt: r.expiresAt.toISOString() };
  }

  async putUrl(
    tenantId: string,
    key: string,
    contentType: string,
    bytes: number,
    limit: number,
  ): Promise<{ url: string; expiresAt: string; headers: Record<string, string> }> {
    this.assertKey(tenantId, key);
    if (!(UPLOAD_TYPES as readonly string[]).includes(contentType) || !Number.isInteger(bytes) || bytes < 1 || bytes > limit) {
      throw apiError(400, 'validation_failed');
    }
    const r = await this.store.presignPut(key, TTL.put, contentType, bytes);
    return { url: r.url, expiresAt: r.expiresAt.toISOString(), headers: r.headers };
  }

  /** Writes the object only when it is not already stored (content-addressed files are immutable). */
  async ensure(tenantId: string, key: string, body: Buffer, contentType: string): Promise<void> {
    this.assertKey(tenantId, key);
    if (!(await this.store.head(key))) await this.store.put(key, body, contentType);
  }

  private build(tenantId: string, segments: string[]): string {
    const key = ['t', tenantId, ...segments].join('/');
    this.assertKey(tenantId, key);
    return key;
  }

  private assertKey(tenantId: string, key: string): void {
    const prefix = `t/${tenantId}/`;
    const bad = () => new Error('storage key outside tenant prefix');
    if (!SEGMENT.test(tenantId) || !key.startsWith(prefix)) throw bad();
    const rest = key.slice(prefix.length).split('/');
    if (rest.length === 0 || !rest.every((s) => s === 'qbank' || s === 'exams' || s === 'answers' || s === 'brand' || SEGMENT.test(s))) throw bad();
  }
}
