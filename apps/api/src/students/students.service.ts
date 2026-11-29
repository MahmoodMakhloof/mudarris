import { Inject, Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { AccessCodesService } from '../access-codes/access-codes.service';
import { generateCardCode } from '../access-codes/codes';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { withTenant } from '../tenancy/with-tenant';

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const view = (s: { id: string; name: string; card_code: string }) => ({ id: s.id, name: s.name, cardCode: s.card_code });

@Injectable()
export class StudentsService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly codes: AccessCodesService,
  ) {}

  async create(tenantId: string, name: string) {
    return withTenant(this.db, tenantId, async (trx) => {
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
      return view(student);
    });
  }

  async list(tenantId: string) {
    const rows = await withTenant(this.db, tenantId, (trx) =>
      trx.selectFrom('students').select(['id', 'name', 'card_code']).where('tenant_id', '=', tenantId).orderBy('created_at').orderBy('id').execute(),
    );
    return rows.map(view);
  }

  async get(tenantId: string, id: string) {
    if (!UUID_RE.test(id)) throw apiError(404, 'not_found', 'Student not found');
    const row = await withTenant(this.db, tenantId, (trx) =>
      trx.selectFrom('students').select(['id', 'name', 'card_code']).where('id', '=', id).where('tenant_id', '=', tenantId).executeTakeFirst(),
    );
    if (!row) throw apiError(404, 'not_found', 'Student not found');
    return view(row);
  }
}
