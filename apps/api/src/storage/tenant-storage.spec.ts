import { MemoryObjectStore } from './memory-object-store';
import { stableGetWindow, TenantStorage } from './tenant-storage';
import { UPLOAD_LIMITS } from './object-store';

const A = '11111111-1111-4111-8111-111111111111';
const B = '22222222-2222-4222-8222-222222222222';
const E = '33333333-3333-4333-8333-333333333333';
const S = '44444444-4444-4444-8444-444444444444';
const P = '55555555-5555-4555-8555-555555555555';
const SHA = 'a'.repeat(64);

describe('TenantStorage', () => {
  const store = new MemoryObjectStore(() => Date.now());
  const ts = new TenantStorage(store);

  it('builds tenant-prefixed keys', () => {
    expect(ts.answerPhotoKey(A, E, S, P)).toBe(`t/${A}/exams/${E}/answers/${S}/${P}`);
    expect(ts.bankImageKey(A, P)).toBe(`t/${A}/qbank/${P}`);
    expect(ts.examFileKey(A, E, 'questions', SHA)).toBe(`t/${A}/exams/${E}/questions-${SHA}.json`);
    expect(ts.examFileKey(A, E, 'essays', SHA)).toBe(`t/${A}/exams/${E}/essays-${SHA}.json`);
  });

  it('builds brand media keys and reads, writes and deletes them', async () => {
    const key = ts.brandKey(A, 'logo', SHA);
    expect(key).toBe(`t/${A}/brand/logo-${SHA}`);
    expect(ts.brandKey(A, 'cover', SHA)).toBe(`t/${A}/brand/cover-${SHA}`);
    expect(() => ts.brandKey(A, 'logo', 'ABC')).toThrow('storage key outside tenant prefix');
    expect(() => ts.brandKey(A, 'avatar' as 'logo', SHA)).toThrow('storage key outside tenant prefix');
    await ts.put(A, key, Buffer.from('png'), 'image/png');
    expect(await ts.get(A, key)).toEqual({ body: Buffer.from('png'), contentType: 'image/png' });
    await expect(ts.get(B, key)).rejects.toThrow('storage key outside tenant prefix');
    await expect(ts.delete(B, key)).rejects.toThrow('storage key outside tenant prefix');
    await ts.delete(A, key);
    expect(await ts.get(A, key)).toBeNull();
    await ts.delete(A, key); // missing key: no error
  });

  it('rejects keys outside the tenant prefix', async () => {
    await expect(ts.getUrl(A, ts.bankImageKey(B, P))).rejects.toThrow('storage key outside tenant prefix');
  });

  it('rejects malformed segments', async () => {
    expect(() => ts.bankImageKey(A, '../x')).toThrow('storage key outside tenant prefix');
    expect(() => ts.examFileKey(A, E, 'questions', 'zz')).toThrow();
    await expect(ts.getUrl(A, `t/${A}/qbank/../x`)).rejects.toThrow('storage key outside tenant prefix');
  });

  it('getUrl returns an ISO expiry and works against the store', async () => {
    const key = ts.bankImageKey(A, P);
    await store.put(key, Buffer.from('img'), 'image/png');
    const r = await ts.getUrl(A, key);
    expect(new Date(r.expiresAt).toISOString()).toBe(r.expiresAt);
    expect((await store.fetch(r.url, { method: 'GET' })).status).toBe(200);
  });

  it('putUrl rejects oversize or non-positive bytes with validation_failed', async () => {
    const key = ts.answerPhotoKey(A, E, S, P);
    await expect(ts.putUrl(A, key, 'image/png', 5_242_881, UPLOAD_LIMITS.answerPhoto)).rejects.toMatchObject({
      status: 400,
      response: { code: 'validation_failed' },
    });
    await expect(ts.putUrl(A, key, 'image/png', 0, UPLOAD_LIMITS.answerPhoto)).rejects.toMatchObject({ status: 400 });
    await expect(ts.putUrl(A, key, 'application/pdf', 10, UPLOAD_LIMITS.answerPhoto)).rejects.toMatchObject({ status: 400 });
    const ok = await ts.putUrl(A, key, 'image/png', 5_242_880, UPLOAD_LIMITS.answerPhoto);
    expect(ok.headers['Content-Type']).toBe('image/png');
  });

  it('ensure puts only when missing', async () => {
    const key = ts.examFileKey(A, E, 'questions', SHA);
    await ts.ensure(A, key, Buffer.from('v1'), 'application/json');
    await ts.ensure(A, key, Buffer.from('v2-longer'), 'application/json');
    expect(await store.head(key)).toEqual({ bytes: 2, contentType: 'application/json' });
  });

  describe('stable (hour-bucketed) GET URLs', () => {
    const H = 3_600_000;
    const bucket = Date.parse('2026-12-10T10:00:00.000Z');

    it('signs at the start of the hour and stays valid at least TTL.get after any instant in it', () => {
      for (const now of [bucket, bucket + 1, bucket + H / 2, bucket + H - 1]) {
        const w = stableGetWindow(now);
        expect(w.signedAt.getTime()).toBe(bucket);
        expect(bucket + w.ttlSeconds * 1000 - now).toBeGreaterThanOrEqual(300_000);
      }
      expect(stableGetWindow(bucket + H).signedAt.getTime()).toBe(bucket + H);
    });

    it('getUrl with a window: identical inside the hour, different across the boundary', async () => {
      const key = ts.answerPhotoKey(A, E, S, P);
      const a = await ts.getUrl(A, key, stableGetWindow(bucket + 5));
      const b = await ts.getUrl(A, key, stableGetWindow(bucket + H - 1));
      const c = await ts.getUrl(A, key, stableGetWindow(bucket + H));
      expect(b).toEqual(a);
      expect(c.url).not.toBe(a.url);
      expect(a.expiresAt).toBe('2026-12-10T11:05:00.000Z');
    });
  });
});
