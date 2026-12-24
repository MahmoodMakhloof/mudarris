import {
  DeleteObjectCommand,
  GetObjectCommand,
  HeadObjectCommand,
  ListObjectsV2Command,
  type ListObjectsV2CommandOutput,
  PutObjectCommand,
  S3Client,
} from '@aws-sdk/client-s3';
import { getSignedUrl } from '@aws-sdk/s3-request-presigner';
import type { ObjectStore } from './object-store';

export interface S3Config {
  endpoint?: string;
  /** The address signed links carry, when it is not `endpoint` (a signature covers the host, so it cannot be swapped later). */
  publicEndpoint?: string;
  region: string;
  bucket: string;
  accessKeyId: string;
  secretAccessKey: string;
  forcePathStyle: boolean;
  /** Tests shorten these; production uses the constants below. */
  connectTimeoutMs?: number;
  requestTimeoutMs?: number;
  maxAttempts?: number;
}

/**
 * The objects are small (the largest is a 1.5 MB cover image): these are generous for a healthy bucket and short
 * for a dead one. Worst case for one call: about 10 s when the bucket does not accept the connection, about 31 s
 * when it accepts and then stalls (three attempts and their backoff).
 */
export const S3_CONNECT_TIMEOUT_MS = 3_000;
export const S3_REQUEST_TIMEOUT_MS = 10_000;
export const S3_MAX_ATTEMPTS = 3;

export class S3ObjectStore implements ObjectStore {
  private readonly client: S3Client;
  /** Signs links and never connects. */
  private readonly signer: S3Client;
  private readonly bucket: string;

  constructor(cfg: S3Config) {
    this.bucket = cfg.bucket;
    this.client = S3ObjectStore.connect(cfg, cfg.endpoint);
    this.signer = cfg.publicEndpoint ? S3ObjectStore.connect(cfg, cfg.publicEndpoint) : this.client;
  }

  private static connect(cfg: S3Config, endpoint: string | undefined): S3Client {
    return new S3Client({
      endpoint: endpoint || undefined,
      region: cfg.region,
      forcePathStyle: cfg.forcePathStyle,
      credentials: { accessKeyId: cfg.accessKeyId, secretAccessKey: cfg.secretAccessKey },
      requestChecksumCalculation: 'WHEN_REQUIRED',
      // A stalled bucket must not hold an API request open: by default the SDK waits for ever. A timed-out
      // attempt is retried like any other transient failure.
      maxAttempts: cfg.maxAttempts ?? S3_MAX_ATTEMPTS,
      requestHandler: {
        connectionTimeout: cfg.connectTimeoutMs ?? S3_CONNECT_TIMEOUT_MS,
        requestTimeout: cfg.requestTimeoutMs ?? S3_REQUEST_TIMEOUT_MS,
        // Without this the handler only logs a warning when requestTimeout passes, and keeps waiting.
        throwOnRequestTimeout: true,
      },
    });
  }

  async put(key: string, body: Buffer, contentType: string): Promise<void> {
    await this.client.send(new PutObjectCommand({ Bucket: this.bucket, Key: key, Body: body, ContentType: contentType }));
  }

  async head(key: string): Promise<{ bytes: number; contentType: string } | null> {
    try {
      const r = await this.client.send(new HeadObjectCommand({ Bucket: this.bucket, Key: key }));
      return { bytes: r.ContentLength ?? 0, contentType: r.ContentType ?? 'application/octet-stream' };
    } catch (err) {
      if (isNotFound(err)) return null;
      throw err;
    }
  }

  async get(key: string): Promise<{ body: Buffer; contentType: string } | null> {
    try {
      const r = await this.client.send(new GetObjectCommand({ Bucket: this.bucket, Key: key }));
      if (!r.Body) return null;
      const body = Buffer.from(await r.Body.transformToByteArray());
      return { body, contentType: r.ContentType ?? 'application/octet-stream' };
    } catch (err) {
      if (isNotFound(err)) return null;
      throw err;
    }
  }

  async delete(key: string): Promise<void> {
    // S3 DeleteObject succeeds for a missing key.
    await this.client.send(new DeleteObjectCommand({ Bucket: this.bucket, Key: key }));
  }

  async *list(prefix: string): AsyncIterable<string> {
    let after: string | undefined;
    do {
      const page: ListObjectsV2CommandOutput = await this.client.send(
        new ListObjectsV2Command({ Bucket: this.bucket, Prefix: prefix, ContinuationToken: after }),
      );
      for (const o of page.Contents ?? []) if (o.Key) yield o.Key;
      after = page.IsTruncated ? page.NextContinuationToken : undefined;
    } while (after);
  }

  async presignGet(key: string, ttlSeconds: number, signedAt?: Date) {
    const signingDate = signedAt ?? new Date();
    const url = await getSignedUrl(this.signer, new GetObjectCommand({ Bucket: this.bucket, Key: key }), { expiresIn: ttlSeconds, signingDate });
    return { url, expiresAt: new Date(signingDate.getTime() + ttlSeconds * 1000) };
  }

  async presignPut(key: string, ttlSeconds: number, contentType: string, bytes: number) {
    const url = await getSignedUrl(
      this.signer,
      new PutObjectCommand({ Bucket: this.bucket, Key: key, ContentType: contentType, ContentLength: bytes }),
      { expiresIn: ttlSeconds, signableHeaders: new Set(['content-type', 'content-length']) },
    );
    // The uploader's HTTP stack sets Content-Length from the body; it must equal the signed value.
    return { url, expiresAt: new Date(Date.now() + ttlSeconds * 1000), headers: { 'Content-Type': contentType } };
  }
}

function isNotFound(err: unknown): boolean {
  const e = err as { name?: string; $metadata?: { httpStatusCode?: number } };
  return e.name === 'NotFound' || e.name === 'NoSuchKey' || e.$metadata?.httpStatusCode === 404;
}
