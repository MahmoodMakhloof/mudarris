export const OBJECT_STORE = Symbol('OBJECT_STORE');

export interface ObjectStore {
  put(key: string, body: Buffer, contentType: string): Promise<void>;
  head(key: string): Promise<{ bytes: number; contentType: string } | null>;
  /** The object's bytes and stored Content-Type, or null when it does not exist. */
  get(key: string): Promise<{ body: Buffer; contentType: string } | null>;
  /** Removes the object; a missing key is not an error. */
  delete(key: string): Promise<void>;
  /** The keys that start with `prefix`, a page at a time. Objects may be deleted on the way. */
  list(prefix: string): AsyncIterable<string>;
  /**
   * `signedAt` fixes the signing time (S3: X-Amz-Date) so repeated calls give the identical URL;
   * it then expires at `signedAt + ttlSeconds`. Default: now.
   */
  presignGet(key: string, ttlSeconds: number, signedAt?: Date): Promise<{ url: string; expiresAt: Date }>;
  /** The URL signs Content-Type and Content-Length; `headers` are those the uploader must send. */
  presignPut(
    key: string,
    ttlSeconds: number,
    contentType: string,
    bytes: number,
  ): Promise<{ url: string; expiresAt: Date; headers: Record<string, string> }>;
}

/** Signed-URL lifetimes in seconds. */
export const TTL = { get: 300, put: 600 } as const;
/** Upload size ceilings in bytes. */
export const UPLOAD_LIMITS = { bankImage: 2_097_152, answerPhoto: 5_242_880 } as const;
export const UPLOAD_TYPES = ['image/jpeg', 'image/png', 'image/webp'] as const;
