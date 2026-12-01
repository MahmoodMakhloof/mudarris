import { Inject, Injectable } from '@nestjs/common';
import { apiError } from '../common/api-error';
import { OBJECT_STORE, TTL, UPLOAD_TYPES, type ObjectStore } from './object-store';

const SEGMENT = /^[0-9a-f-]{36}$|^(questions|essays)-[0-9a-f]{64}\.json$/;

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

  async getUrl(tenantId: string, key: string): Promise<{ url: string; expiresAt: string }> {
    this.assertKey(tenantId, key);
    const r = await this.store.presignGet(key, TTL.get);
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
    if (rest.length === 0 || !rest.every((s) => s === 'qbank' || s === 'exams' || s === 'answers' || SEGMENT.test(s))) throw bad();
  }
}
