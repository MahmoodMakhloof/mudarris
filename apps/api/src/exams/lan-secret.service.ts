import { randomBytes } from 'node:crypto';
import { Inject, Injectable } from '@nestjs/common';
import type { Kysely, Transaction } from 'kysely';
import { decryptCode, encryptCode } from '../access-codes/codes';
import { AuditService } from '../audit/audit.service';
import type { AccessClaims } from '../auth/tokens';
import { CLOCK, type Clock } from '../common/clock';
import { ENV, Env } from '../config/env.module';
import { KYSELY } from '../db/kysely';
import { Permission } from '../permissions/permission.enum';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';
import { LAN_SECRET_GRACE_MS } from './lan-proof';

export interface LanSecretView {
  current: { version: number; secret: string };
  /** The latest rotated-out version while still inside its 24 h grace window, else null. */
  previous: { version: number; secret: string; validUntil: string } | null;
}

/** The rotate response: secrets only for a caller who may read them (R10). */
export type LanSecretRotateView = LanSecretView | { current: { version: number }; previous: { version: number; validUntil: string } | null };

/** R10 least privilege: the secret is readable with run_exams (GET /exams/lan-secret) or as the owner. */
const mayReadSecret = (user: AccessClaims): boolean => user.role === 'owner' || user.perms.includes(Permission.RunExams);

/**
 * Per-tenant LAN exam HMAC secret (exam_lan_secrets, not synced). 32 random bytes, base64url, stored
 * AES-256-GCM under CODE_ENC_KEY. Version 1 is created lazily on first read.
 */
@Injectable()
export class LanSecretService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(ENV) private readonly env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    private readonly audit: AuditService,
  ) {}

  /** Current + in-grace previous secret, creating version 1 if the tenant has none. (2e student-code scope reuses this.) */
  forTenant(tenantId: string): Promise<LanSecretView> {
    return withTenant(this.db, tenantId, async (trx) => {
      await this.ensureCurrent(trx, tenantId);
      return this.view(trx, tenantId);
    });
  }

  /**
   * Live secrets for a family device, newest first: the current version (created if missing) plus the previous one
   * while `now < validUntil`. Raw secrets: callers must derive from them and never return them (family credentials).
   */
  async liveSecrets(tenantId: string): Promise<Array<{ version: number; secretB64url: string }>> {
    const v = await this.forTenant(tenantId);
    const out = [{ version: v.current.version, secretB64url: v.current.secret }];
    if (v.previous) out.push({ version: v.previous.version, secretB64url: v.previous.secret });
    return out;
  }

  /**
   * Retires the current version and inserts version + 1 in one transaction (current row locked FOR
   * UPDATE). A caller who may not read the secret (manage_settings without run_exams) gets versions
   * and validUntil only (R10); the teacher app re-reads with GET.
   */
  async rotate(user: AccessClaims): Promise<LanSecretRotateView> {
    const view = await this.rotateView(user);
    if (mayReadSecret(user)) return view;
    return {
      current: { version: view.current.version },
      previous: view.previous && { version: view.previous.version, validUntil: view.previous.validUntil },
    };
  }

  private rotateView(user: AccessClaims): Promise<LanSecretView> {
    const tenantId = user.tid;
    return withTenant(this.db, tenantId, async (trx) => {
      let cur: { version: number } | undefined;
      // A concurrent rotation that committed while we waited for the lock leaves our locked row retired
      // (re-checked, so no row); the next statement's snapshot sees its new current version.
      for (let i = 0; i < 5 && !cur; i++) {
        await this.ensureCurrent(trx, tenantId);
        cur = await trx
          .selectFrom('exam_lan_secrets')
          .select('version')
          .where('tenant_id', '=', tenantId)
          .where('retired_at', 'is', null)
          .forUpdate()
          .executeTakeFirst();
      }
      if (!cur) throw new Error('exam_lan_secrets: no current version to rotate');
      const toVersion = cur.version + 1;
      await trx
        .updateTable('exam_lan_secrets')
        .set({ retired_at: new Date(this.clock()) })
        .where('tenant_id', '=', tenantId)
        .where('version', '=', cur.version)
        .execute();
      await trx.insertInto('exam_lan_secrets').values({ tenant_id: tenantId, version: toVersion, secret_enc: this.newSecretEnc() }).execute();
      await this.audit.record(trx, {
        tenantId,
        actorType: 'staff',
        actorId: user.sub,
        action: 'exam_lan_secret.rotated',
        entity: 'exam_lan_secret',
        data: { fromVersion: cur.version, toVersion },
      });
      return this.view(trx, tenantId);
    });
  }

  private newSecretEnc(): string {
    return encryptCode(randomBytes(32).toString('base64url'), this.env.CODE_ENC_KEY).toString('base64');
  }

  private decrypt(secretEnc: string): string {
    return decryptCode(Buffer.from(secretEnc, 'base64'), this.env.CODE_ENC_KEY);
  }

  /** Inserts version 1 unless a current version exists; concurrent first calls converge via ON CONFLICT DO NOTHING. */
  private async ensureCurrent(trx: Transaction<DB>, tenantId: string): Promise<void> {
    const cur = await trx.selectFrom('exam_lan_secrets').select('version').where('tenant_id', '=', tenantId).where('retired_at', 'is', null).executeTakeFirst();
    if (cur) return;
    await trx
      .insertInto('exam_lan_secrets')
      .values({ tenant_id: tenantId, version: 1, secret_enc: this.newSecretEnc() })
      .onConflict((oc) => oc.doNothing())
      .execute();
  }

  private async view(trx: Transaction<DB>, tenantId: string): Promise<LanSecretView> {
    const cur = await trx
      .selectFrom('exam_lan_secrets')
      .select(['version', 'secret_enc'])
      .where('tenant_id', '=', tenantId)
      .where('retired_at', 'is', null)
      .executeTakeFirst();
    if (!cur) throw new Error('exam_lan_secrets: no current version');
    const prev = await trx
      .selectFrom('exam_lan_secrets')
      .select(['version', 'secret_enc', 'retired_at'])
      .where('tenant_id', '=', tenantId)
      .where('retired_at', 'is not', null)
      .orderBy('version', 'desc')
      .limit(1)
      .executeTakeFirst();
    const validUntil = prev?.retired_at ? prev.retired_at.getTime() + LAN_SECRET_GRACE_MS : 0;
    return {
      current: { version: cur.version, secret: this.decrypt(cur.secret_enc) },
      previous: prev && validUntil > this.clock() ? { version: prev.version, secret: this.decrypt(prev.secret_enc), validUntil: new Date(validUntil).toISOString() } : null,
    };
  }
}
