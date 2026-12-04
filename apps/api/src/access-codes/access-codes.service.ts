import { Inject, Injectable } from '@nestjs/common';
import { Kysely, Transaction } from 'kysely';
import { AuditService } from '../audit/audit.service';
import type { AccessClaims } from '../auth/tokens';
import type { AccessScope } from '../common/access-scope';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { ENV, Env } from '../config/env.module';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { OnboardingService } from '../billing/onboarding.service';
import { withTenant } from '../tenancy/with-tenant';
import { decryptCode, encryptCode, formatCode, generateCode, hmacCode } from './codes';


@Injectable()
export class AccessCodesService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(ENV) private readonly env: Env,
    private readonly audit: AuditService,
    private readonly onboarding: OnboardingService,
  ) {}

  /** Inserts an active code for (student, scope); retries on the (astronomically rare) code_hmac collision. */
  async createCode(trx: Transaction<DB>, tenantId: string, studentId: string, scope: AccessScope): Promise<string> {
    for (let i = 0; i < 5; i++) {
      const code = generateCode();
      const inserted = await trx
        .insertInto('access_codes')
        .values({
          id: newId(),
          tenant_id: tenantId,
          student_id: studentId,
          scope,
          code_hmac: hmacCode(code, this.env.CODE_PEPPER),
          code_enc: encryptCode(code, this.env.CODE_ENC_KEY),
        })
        .onConflict((oc) => oc.column('code_hmac').doNothing())
        .returning('id')
        .executeTakeFirst();
      if (inserted) return code;
    }
    throw new Error('could not generate a unique access code');
  }

  /** 404 unless the student exists in this tenant; `lock` row-locks it to serialise code rotation per student. */
  private async requireStudent(trx: Transaction<DB>, tenantId: string, studentId: string, lock = false): Promise<void> {
    const q = trx.selectFrom('students').select('id').where('id', '=', studentId).where('tenant_id', '=', tenantId);
    // FOR NO KEY UPDATE: serialises rotations without blocking FK inserts (KEY SHARE) that reference the student.
    const s = await (lock ? q.forNoKeyUpdate() : q).executeTakeFirst();
    if (!s) throw apiError(404, 'not_found', 'Student not found');
  }

  async show(tenantId: string, studentId: string): Promise<{ parent: string; student: string }> {
    return withTenant(this.db, tenantId, async (trx) => {
      await this.requireStudent(trx, tenantId, studentId);
      const rows = await trx
        .selectFrom('access_codes')
        .select(['scope', 'code_enc'])
        .where('student_id', '=', studentId)
        .where('tenant_id', '=', tenantId)
        .where('active', '=', true)
        .execute();
      const out = { parent: '', student: '' };
      for (const r of rows) out[r.scope] = formatCode(decryptCode(r.code_enc, this.env.CODE_ENC_KEY));
      // A teacher viewing/copying a code is the "shared" signal.
      if (rows.length > 0) await this.onboarding.reachSafe(trx, tenantId, 'family_code_shared');
      return out;
    });
  }

  async rotate(user: AccessClaims, studentId: string, scope: AccessScope): Promise<{ code: string }> {
    try {
      return await this.rotateLocked(user, studentId, scope);
    } catch (e) {
      // Concurrent rotations are serialised by the student lock; this is only a last-resort guard.
      const pg = e as { code?: string; constraint?: string };
      if (pg?.code === '23505' && pg.constraint === 'access_codes_one_active_idx') {
        throw apiError(409, 'conflict', 'The code was rotated concurrently; try again');
      }
      throw e;
    }
  }

  private rotateLocked(user: AccessClaims, studentId: string, scope: AccessScope): Promise<{ code: string }> {
    return withTenant(this.db, user.tid, async (trx) => {
      await this.requireStudent(trx, user.tid, studentId, true);
      const old = await trx
        .selectFrom('access_codes')
        .select('id')
        .where('student_id', '=', studentId)
        .where('tenant_id', '=', user.tid)
        .where('scope', '=', scope)
        .where('active', '=', true)
        .forUpdate()
        .executeTakeFirst();
      if (old) {
        await trx.updateTable('access_codes').set({ active: false, rotated_at: new Date() }).where('id', '=', old.id).execute();
        await trx
          .updateTable('family_devices')
          .set({ revoked_at: new Date() })
          .where('access_code_id', '=', old.id)
          .where('revoked_at', 'is', null)
          .execute();
      }
      const code = await this.createCode(trx, user.tid, studentId, scope);
      await this.audit.record(trx, {
        tenantId: user.tid,
        actorType: 'staff',
        actorId: user.sub,
        action: 'access_code.rotated',
        entity: 'student',
        entityId: studentId,
        data: { scope },
      });
      await this.onboarding.reachSafe(trx, user.tid, 'family_code_shared');
      return { code: formatCode(code) };
    });
  }

  async listDevices(tenantId: string, studentId: string) {
    return withTenant(this.db, tenantId, async (trx) => {
      await this.requireStudent(trx, tenantId, studentId);
      return trx
        .selectFrom('family_devices as d')
        .innerJoin('access_codes as c', (j) => j.onRef('c.id', '=', 'd.access_code_id').onRef('c.tenant_id', '=', 'd.tenant_id'))
        .select(['d.id', 'c.scope', 'd.device_name', 'd.last_seen_at', 'd.revoked_at'])
        .where('c.student_id', '=', studentId)
        .where('d.tenant_id', '=', tenantId)
        .orderBy('d.id')
        .execute();
    });
  }

  async revokeDevice(user: AccessClaims, studentId: string, deviceId: string): Promise<void> {
    await withTenant(this.db, user.tid, async (trx) => {
      await this.requireStudent(trx, user.tid, studentId);
      const dev = await trx
        .selectFrom('family_devices as d')
        .innerJoin('access_codes as c', (j) => j.onRef('c.id', '=', 'd.access_code_id').onRef('c.tenant_id', '=', 'd.tenant_id'))
        .select('d.id')
        .where('d.id', '=', deviceId)
        .where('d.tenant_id', '=', user.tid)
        .where('d.revoked_at', 'is', null)
        .where('c.student_id', '=', studentId)
        .forUpdate('d')
        .executeTakeFirst();
      if (!dev) throw apiError(404, 'not_found', 'Device not found');
      await trx.updateTable('family_devices').set({ revoked_at: new Date() }).where('id', '=', deviceId).execute();
      await this.audit.record(trx, {
        tenantId: user.tid,
        actorType: 'staff',
        actorId: user.sub,
        action: 'family_device.revoked',
        entity: 'family_device',
        entityId: deviceId,
        data: { studentId },
      });
    });
  }
}
