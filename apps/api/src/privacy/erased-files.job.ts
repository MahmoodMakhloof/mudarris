import { Inject, Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { TTL } from '../storage/object-store';
import { TenantStorage } from '../storage/tenant-storage';
import { withPlatform } from '../tenancy/with-platform';

const BATCH = 50;

/**
 * Removes the files of whoever was erased from the database (`erasures`, 0044): a student's answer photos, or everything a
 * teacher stored. It waits until the last upload link given before the erasure has run out, or a photo sent on it would stay.
 * A bucket that fails leaves the row waiting, and the next run looks again. Safe to run twice.
 */
@Injectable()
export class ErasedFilesJob {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly storage: TenantStorage,
  ) {}

  async runOnce(now: Date): Promise<{ erasures: number; files: number }> {
    const before = new Date(now.getTime() - 2 * TTL.put * 1000);
    let erasures = 0;
    let files = 0;
    for (;;) {
      const waiting = await withPlatform(this.db, (trx) =>
        trx
          .selectFrom('erasures')
          .select(['id', 'owner_tenant_id', 'student_id'])
          .where('erased_at', '<', before)
          .where('files_erased_at', 'is', null)
          .orderBy('erased_at')
          .limit(BATCH)
          .execute(),
      );
      for (const e of waiting) {
        files += e.student_id
          ? await this.storage.eraseStudent(e.owner_tenant_id, e.student_id)
          : await this.storage.eraseTenant(e.owner_tenant_id);
        await withPlatform(this.db, (trx) => trx.updateTable('erasures').set({ files_erased_at: now }).where('id', '=', e.id).execute());
        erasures++;
      }
      if (waiting.length < BATCH) return { erasures, files };
    }
  }
}
