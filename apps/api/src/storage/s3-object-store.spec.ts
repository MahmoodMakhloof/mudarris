import { createServer, type AddressInfo, type Server, type Socket } from 'node:net';
import { S3_CONNECT_TIMEOUT_MS, S3_MAX_ATTEMPTS, S3_REQUEST_TIMEOUT_MS, S3ObjectStore } from './s3-object-store';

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

  it('signs links for the public address when the bucket has one of its own', async () => {
    const own = new S3ObjectStore({
      endpoint: 'http://files.internal:7070',
      publicEndpoint: 'https://files.example.com',
      region: 'us-east-1',
      bucket: 'b',
      accessKeyId: 'k',
      secretAccessKey: 's',
      forcePathStyle: true,
    });
    expect((await own.presignGet(key, 300)).url).toMatch(`https://files.example.com/b/${key}?`);
    expect((await own.presignPut(key, 600, 'image/png', 1)).url).toMatch(`https://files.example.com/b/${key}?`);
  });
});

// A local socket that accepts the connection and never answers: what a stalled bucket looks like to the API.
describe('S3ObjectStore against a bucket that accepts the connection and never answers', () => {
  let server: Server;
  let endpoint: string;
  let connections = 0;
  const open = new Set<Socket>();

  beforeAll(async () => {
    server = createServer((socket) => {
      connections += 1;
      open.add(socket);
      socket.on('error', () => undefined);
      socket.on('close', () => open.delete(socket));
    });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    endpoint = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  });

  afterAll(async () => {
    for (const socket of open) socket.destroy();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  it('gives up after the request timeout on every attempt instead of waiting for ever', async () => {
    const store = new S3ObjectStore({
      endpoint,
      region: 'us-east-1',
      bucket: 'b',
      accessKeyId: 'k',
      secretAccessKey: 's',
      forcePathStyle: true,
      requestTimeoutMs: 200,
      maxAttempts: 2,
    });
    const started = Date.now();
    await expect(store.head('some/key')).rejects.toMatchObject({ name: 'TimeoutError' });
    expect(Date.now() - started).toBeLessThan(5_000);
    expect(connections).toBe(2);
  });

  it('production limits: one call cannot hold a request for more than about half a minute', () => {
    expect(S3_CONNECT_TIMEOUT_MS).toBeLessThanOrEqual(5_000);
    expect(S3_MAX_ATTEMPTS * S3_REQUEST_TIMEOUT_MS).toBeLessThanOrEqual(30_000);
  });
});
