import { MemoryObjectStore } from './memory-object-store';

const A = '11111111-1111-4111-8111-111111111111';
const B = '22222222-2222-4222-8222-222222222222';
const keyA = `t/${A}/qbank/33333333-3333-4333-8333-333333333333`;

describe('MemoryObjectStore', () => {
  let now = 1_000_000_000_000;
  const store = new MemoryObjectStore(() => now);
  beforeEach(() => {
    now = 1_000_000_000_000;
  });

  it('signed GET works until the TTL and fails with expired after', async () => {
    await store.put(keyA, Buffer.from('hello'), 'image/png');
    const { url, expiresAt } = await store.presignGet(keyA, 300);
    expect(expiresAt.getTime()).toBe(now + 300_000);
    now += 300_000;
    const ok = await store.fetch(url, { method: 'GET' });
    expect(ok.status).toBe(200);
    expect(ok.body?.toString()).toBe('hello');
    now += 1_000;
    expect(await store.fetch(url, { method: 'GET' })).toMatchObject({ status: 403, code: 'expired' });
  });

  it('a URL with the tenant segment swapped fails the signature', async () => {
    await store.put(keyA, Buffer.from('x'), 'image/png');
    const { url } = await store.presignGet(keyA, 300);
    const swapped = url.replace(`t/${A}/`, `t/${B}/`);
    expect(swapped).not.toBe(url);
    expect(await store.fetch(swapped, { method: 'GET' })).toMatchObject({ status: 403, code: 'signature' });
  });

  it('a missing or tampered signature is 403 signature; GET of a missing key is 404', async () => {
    const { url } = await store.presignGet(`t/${A}/qbank/99999999-9999-4999-8999-999999999999`, 300);
    expect(await store.fetch(url.replace(/s=[0-9a-f]+/, 's=00'), { method: 'GET' })).toMatchObject({ status: 403, code: 'signature' });
    expect(await store.fetch(url.replace(/&s=[0-9a-f]+/, ''), { method: 'GET' })).toMatchObject({ status: 403, code: 'signature' });
    expect((await store.fetch(url, { method: 'GET' })).status).toBe(404);
  });

  it('a GET URL cannot be used for PUT', async () => {
    const { url } = await store.presignGet(keyA, 300);
    expect(await store.fetch(url, { method: 'PUT', body: Buffer.from('x') })).toMatchObject({ status: 403, code: 'signature' });
  });

  it('signed PUT enforces the exact length, then head reports the object', async () => {
    const key = `t/${A}/qbank/44444444-4444-4444-8444-444444444444`;
    const { url, headers } = await store.presignPut(key, 600, 'image/jpeg', 10);
    expect(headers['Content-Type']).toBe('image/jpeg');
    expect(await store.fetch(url, { method: 'PUT', body: Buffer.alloc(11), headers })).toMatchObject({ status: 413, code: 'length' });
    expect(await store.head(key)).toBeNull();
    expect((await store.fetch(url, { method: 'PUT', body: Buffer.alloc(10), headers })).status).toBe(200);
    expect(await store.head(key)).toEqual({ bytes: 10, contentType: 'image/jpeg' });
  });

  it('a fixed signing time gives the identical URL at any later instant (stable family bodies)', async () => {
    const signedAt = new Date(1_000_000_000_000 - 1_000_000);
    const a = await store.presignGet(keyA, 3900, signedAt);
    now += 60_000;
    const b = await store.presignGet(keyA, 3900, signedAt);
    expect(b.url).toBe(a.url);
    expect(a.expiresAt.getTime()).toBe(signedAt.getTime() + 3_900_000);
    await store.put(keyA, Buffer.from('x'), 'image/png');
    expect((await store.fetch(a.url, { method: 'GET' })).status).toBe(200);
    now = signedAt.getTime() + 3_900_001;
    expect(await store.fetch(a.url, { method: 'GET' })).toMatchObject({ status: 403, code: 'expired' });
  });
});
