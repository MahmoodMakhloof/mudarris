import { Inject, Injectable } from '@nestjs/common';
import { Kysely, Transaction } from 'kysely';
import { AccessCodesService } from '../access-codes/access-codes.service';
import { generateCardCode } from '../access-codes/codes';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { SyncWriter } from '../sync/sync-writer';
import { withTenant } from '../tenancy/with-tenant';

export const studentView = (s: { id: string; name: string; card_code: string }) => ({ id: s.id, name: s.name, cardCode: s.card_code });

@Injectable()
export class StudentsService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly codes: AccessCodesService,
    private readonly writer: SyncWriter,
  ) {}

  async create(tenantId: string, name: string) {
    // students is synced: write through SyncWriter (tenant seq lock first, R6).
    const { result } = await this.writer.run(tenantId, async (trx) => {
      let student: { id: string; name: string; card_code: string } | undefined;
      for (let i = 0; i < 5 && !student; i++) {
        student = await trx
          .insertInto('students')
          .values({ id: newId(), tenant_id: tenantId, name, card_code: generateCardCode() })
          .onConflict((oc) => oc.columns(['tenant_id', 'card_code']).doNothing())
          .returning(['id', 'name', 'card_code'])
          .executeTakeFirst();
      }
      if (!student) throw new Error('could not generate a unique card code');
      await this.codes.createCode(trx, tenantId, student.id, 'parent');
      await this.codes.createCode(trx, tenantId, student.id, 'student');
      return studentView(student);
    });
    return result;
  }

  /**
   * Updates the given fields inside the caller's SyncWriter transaction; null when
   * the student does not exist in this tenant. Unchanged values bump no seq (the
   * feed trigger ignores no-op updates).
   */
  async patch(trx: Transaction<DB>, tenantId: string, id: string, fields: { name?: string }) {
    const row = await trx
      .updateTable('students')
      .set(fields)
      .where('id', '=', id)
      .where('tenant_id', '=', tenantId)
      .returning(['id', 'name', 'card_code'])
      .executeTakeFirst();
    return row ? studentView(row) : null;
  }

  async list(tenantId: string) {
    const rows = await withTenant(this.db, tenantId, (trx) =>
      trx.selectFrom('students').select(['id', 'name', 'card_code']).where('tenant_id', '=', tenantId).orderBy('created_at').orderBy('id').execute(),
    );
    return rows.map(studentView);
  }

  async get(tenantId: string, id: string) {
    const row = await withTenant(this.db, tenantId, (trx) =>
      trx.selectFrom('students').select(['id', 'name', 'card_code']).where('id', '=', id).where('tenant_id', '=', tenantId).executeTakeFirst(),
    );
    if (!row) throw apiError(404, 'not_found', 'Student not found');
    return studentView(row);
  }
}
