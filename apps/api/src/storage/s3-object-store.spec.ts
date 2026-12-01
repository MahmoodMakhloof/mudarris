import { S3ObjectStore } from './s3-object-store';

// No network: presigning is a local computation. Guards that the AWS SDK loads under Jest (CJS).
describe('S3ObjectStore presigning', () => {
  const store = new S3ObjectStore({ endpoint: 'http://minio.invalid:9000', region: 'us-east-1', bucket: 'b', accessKeyId: 'k', secretAccessKey: 's', forcePathStyle: true });
  const key = 't/11111111-1111-4111-8111-111111111111/qbank/22222222-2222-4222-8222-222222222222';

  it('signs GET with an expiry', async () => {
    const { url, expiresAt } = await store.presignGet(key, 300);
    expect(url).toContain('minio.invalid:9000/b/' + key);
    expect(url).toContain('X-Amz-Expires=300');
    expect(expiresAt.getTime()).toBeGreaterThan(Date.now());
  });

  it('signs PUT with content-type and content-length', async () => {
    const { url, headers } = await store.presignPut(key, 600, 'image/png', 1234);
    expect(decodeURIComponent(url)).toMatch(/X-Amz-SignedHeaders=[^&]*content-length/);
    expect(decodeURIComponent(url)).toMatch(/X-Amz-SignedHeaders=[^&]*content-type/);
    expect(headers['Content-Type']).toBe('image/png');
  });

  it('a fixed signing time signs X-Amz-Date with it and gives the identical URL', async () => {
    const signedAt = new Date('2026-12-10T10:00:00.000Z');
    const a = await store.presignGet(key, 3900, signedAt);
    const b = await store.presignGet(key, 3900, signedAt);
    expect(b.url).toBe(a.url);
    expect(a.url).toContain('X-Amz-Date=20261210T100000Z');
    expect(a.url).toContain('X-Amz-Expires=3900');
    expect(a.expiresAt.toISOString()).toBe('2026-12-10T11:05:00.000Z');
  });
});
