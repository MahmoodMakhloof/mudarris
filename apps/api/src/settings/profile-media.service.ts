import { createHash } from 'node:crypto';
import { Inject, Injectable, Logger } from '@nestjs/common';
import { Kysely } from 'kysely';
import { AuditService } from '../audit/audit.service';
import { apiError } from '../common/api-error';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { TenantStorage } from '../storage/tenant-storage';
import { SyncWriter } from '../sync/sync-writer';
import { withTenant } from '../tenancy/with-tenant';
import { sniffImage, type SniffedType } from './image-sniff';
import { SLUG_RE } from './profile.service';

export const MEDIA_KINDS = ['logo', 'cover'] as const;
export type MediaKind = (typeof MEDIA_KINDS)[number];

/** Accepted request Content-Types (also the raw body parser's `type` list). */
export const MEDIA_TYPES: readonly SniffedType[] = ['image/png', 'image/jpeg', 'image/webp'];
/** Raw body limit for /profile/media; equals MEDIA_RULES.cover.maxBytes. */
export const MEDIA_BODY_LIMIT = '1536kb';

export const MEDIA_RULES = {
  logo: { maxBytes: 524288, minSide: 128, maxSide: 4096 },
  cover: { maxBytes: 1572864, minWidth: 960, minHeight: 320, maxSide: 6000 },
} as const;

/** Length of the public `v` (and the profile's logoVersion/coverVersion): a sha256 prefix. */
const VERSION_LEN = 16;

const COLS = {
  logo: { sha: 'logo_sha256', type: 'logo_type' },
  cover: { sha: 'cover_sha256', type: 'cover_type' },
} as const;

export function isMediaKind(k: unknown): k is MediaKind {
  return typeof k === 'string' && (MEDIA_KINDS as readonly string[]).includes(k);
}

function fitsRules(kind: MediaKind, bytes: number, w: number, h: number): boolean {
  if (kind === 'logo') {
    const r = MEDIA_RULES.logo;
    return bytes <= r.maxBytes && Math.min(w, h) >= r.minSide && Math.max(w, h) <= r.maxSide;
  }
  const r = MEDIA_RULES.cover;
  return bytes <= r.maxBytes && w >= r.minWidth && h >= r.minHeight && Math.max(w, h) <= r.maxSide;
}

/** Teacher page logo and cover: sniffed uploads, content-addressed objects, a public read by slug. */
@Injectable()
export class ProfileMediaService {
  private readonly logger = new Logger(ProfileMediaService.name);

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly writer: SyncWriter,
    private readonly storage: TenantStorage,
    private readonly audit: AuditService,
  ) {}

  /**
   * Checks run in this order: the magic bytes must be PNG/JPEG/WebP and equal the declared
   * Content-Type (else 415 unsupported_media), then size and dimensions (else 400 validation_failed).
   */
  async upload(actor: { tid: string; sub: string }, kind: MediaKind, body: unknown, contentType: string | undefined) {
    const buf = Buffer.isBuffer(body) ? body : null;
    const sniffed = buf ? sniffImage(buf) : null;
    const declared = (contentType ?? '').split(';')[0].trim().toLowerCase();
    if (!buf || !sniffed || sniffed.type !== declared) {
      throw apiError(415, 'unsupported_media', 'Only PNG, JPEG or WebP images are accepted');
    }
    if (!fitsRules(kind, buf.length, sniffed.width, sniffed.height)) {
      throw apiError(400, 'validation_failed', `The ${kind} image is too large or its size is out of range`);
    }
    const sha = createHash('sha256').update(buf).digest('hex');
    // Content-addressed: writing first is safe; an aborted transaction leaves an unreferenced object.
    await this.storage.put(actor.tid, this.storage.brandKey(actor.tid, kind, sha), buf, sniffed.type);
    const { result: before } = await this.writer.run(actor.tid, async (trx) => {
      const prev = await this.current(trx, actor.tid, kind);
      await trx
        .updateTable('teacher_profiles')
        .set({ [COLS[kind].sha]: sha, [COLS[kind].type]: sniffed.type })
        .where('tenant_id', '=', actor.tid)
        .execute();
      if (prev !== sha) await this.record(trx, actor, kind, prev, sha);
      return prev;
    });
    if (before && before !== sha) await this.dropObject(actor.tid, kind, before);
    return { kind, version: sha.slice(0, VERSION_LEN) };
  }

  /** Clears the media (404 not_found when none is set), audits, then deletes the object. */
  async remove(actor: { tid: string; sub: string }, kind: MediaKind): Promise<void> {
    const { result: before } = await this.writer.run(actor.tid, async (trx) => {
      const prev = await this.current(trx, actor.tid, kind);
      if (!prev) throw apiError(404, 'not_found', `No ${kind} is set`);
      await trx
        .updateTable('teacher_profiles')
        .set({ [COLS[kind].sha]: null, [COLS[kind].type]: null })
        .where('tenant_id', '=', actor.tid)
        .execute();
      await this.record(trx, actor, kind, prev, null);
      return prev;
    });
    await this.dropObject(actor.tid, kind, before);
  }

  /** The current media of the tenant whose current slug is `slug` (history is not followed), or null. */
  async readPublic(slug: string, kind: MediaKind): Promise<{ body: Buffer; contentType: string; version: string } | null> {
    if (!SLUG_RE.test(slug)) return null;
    const t = await this.db.selectFrom('tenants').select('id').where('slug', '=', slug).executeTakeFirst();
    if (!t) return null;
    const sha = await withTenant(this.db, t.id, (trx) => this.current(trx, t.id, kind));
    if (!sha) return null;
    const obj = await this.storage.get(t.id, this.storage.brandKey(t.id, kind, sha));
    if (!obj) return null;
    return { ...obj, version: sha.slice(0, VERSION_LEN) };
  }

  private async current(trx: Kysely<DB>, tenantId: string, kind: MediaKind): Promise<string | null> {
    const row = await trx
      .selectFrom('teacher_profiles')
      .select(COLS[kind].sha)
      .where('tenant_id', '=', tenantId)
      .executeTakeFirst();
    if (!row) throw apiError(404, 'not_found', 'Profile not found');
    return (row as Record<string, string | null>)[COLS[kind].sha];
  }

  private record(trx: Kysely<DB>, actor: { tid: string; sub: string }, kind: MediaKind, before: string | null, after: string | null) {
    return this.audit.record(trx, {
      tenantId: actor.tid,
      actorType: 'staff',
      actorId: actor.sub,
      action: 'settings.media_changed',
      entity: 'teacher_profile',
      entityId: actor.tid,
      data: { kind, before, after },
    });
  }

  /**
   * Best effort, after commit: deletes the replaced object unless the row points at it again (a
   * concurrent re-upload of the same bytes). A failure leaves an orphan object, never a broken page.
   */
  private async dropObject(tenantId: string, kind: MediaKind, sha: string): Promise<void> {
    try {
      const now = await withTenant(this.db, tenantId, (trx) => this.current(trx, tenantId, kind));
      if (now === sha) return;
      await this.storage.delete(tenantId, this.storage.brandKey(tenantId, kind, sha));
    } catch (err) {
      this.logger.warn(`could not delete old ${kind} of tenant ${tenantId}: ${(err as Error).message}`);
    }
  }
}
