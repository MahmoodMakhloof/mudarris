import { S3Client, CreateBucketCommand } from '@aws-sdk/client-s3';
import { S3ObjectStore } from '../../src/storage/s3-object-store';

const endpoint = process.env.S3_TEST_ENDPOINT;
const d = endpoint ? describe : describe.skip;

d('S3ObjectStore contract (MinIO)', () => {
  const bucket = process.env.S3_TEST_BUCKET ?? 'mudarris-test';
  const accessKeyId = process.env.S3_TEST_ACCESS_KEY_ID ?? 'minioadmin';
  const secretAccessKey = process.env.S3_TEST_SECRET_ACCESS_KEY ?? 'minioadmin';
  let store: S3ObjectStore;
  const key = `t/11111111-1111-4111-8111-111111111111/qbank/${crypto.randomUUID()}`;

  beforeAll(async () => {
    const client = new S3Client({ endpoint, region: 'us-east-1', forcePathStyle: true, credentials: { accessKeyId, secretAccessKey } });
    await client.send(new CreateBucketCommand({ Bucket: bucket })).catch(() => undefined);
    store = new S3ObjectStore({ endpoint, region: 'us-east-1', bucket, accessKeyId, secretAccessKey, forcePathStyle: true });
  });

  it('put/head/presignGet round-trip', async () => {
    await store.put(key, Buffer.from('hello'), 'image/png');
    expect(await store.head(key)).toEqual({ bytes: 5, contentType: 'image/png' });
    expect(await store.head(`${key}-missing`)).toBeNull();
    const { url } = await store.presignGet(key, 60);
    const res = await fetch(url);
    expect(res.status).toBe(200);
    expect(Buffer.from(await res.arrayBuffer()).toString()).toBe('hello');
  });

  it('get returns bytes and type; delete removes; missing keys are null / no error', async () => {
    const k = `t/11111111-1111-4111-8111-111111111111/brand/logo-${'a'.repeat(64)}`;
    await store.put(k, Buffer.from('png-bytes'), 'image/png');
    expect(await store.get(k)).toEqual({ body: Buffer.from('png-bytes'), contentType: 'image/png' });
    await store.delete(k);
    expect(await store.get(k)).toBeNull();
    await store.delete(k);
  });

  it('presigned PUT with a wrong Content-Length fails; the right one succeeds', async () => {
    const k = `t/11111111-1111-4111-8111-111111111111/qbank/${crypto.randomUUID()}`;
    const { url, headers } = await store.presignPut(k, 60, 'image/jpeg', 10);
    const bad = await fetch(url, { method: 'PUT', body: Buffer.alloc(11), headers });
    expect(bad.ok).toBe(false);
    const good = await fetch(url, { method: 'PUT', body: Buffer.alloc(10), headers });
    expect(good.ok).toBe(true);
    expect(await store.head(k)).toEqual({ bytes: 10, contentType: 'image/jpeg' });
  });

  it('a GET after expiry fails', async () => {
    const { url } = await store.presignGet(key, 1);
    await new Promise((r) => setTimeout(r, 2500));
    expect((await fetch(url)).ok).toBe(false);
  });
});
