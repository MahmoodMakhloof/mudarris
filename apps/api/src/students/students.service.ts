import { OnboardingService } from '../billing/onboarding.service';
import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql, Transaction } from 'kysely';
import { AccessCodesService } from '../access-codes/access-codes.service';
import { generateCardCode } from '../access-codes/codes';
import { PlanLimitError, PlanLimitsService } from '../billing/plan-limits.service';
import { apiError } from '../common/api-error';
import { newId } from '../common/ids';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { SyncWriter } from '../sync/sync-writer';
import { CommandRejection } from '../sync/commands/command.types';
import { withTenant } from '../tenancy/with-tenant';
import { listStudentViews, loadStudentViews, type StudentView } from './student.view';

export { studentView, type StudentView } from './student.view';

/** Camel-case fields a student can carry (all optional except `name` on create). */
export interface StudentFields {
  name: string;
  phone: string | null;
  parentName: string | null;
  parentPhone: string | null;
  groupId: string | null;
  discountType: 'none' | 'sibling' | 'free' | 'custom';
  discountValue: string;
  discountIsPercent: boolean;
  exemptionReason: string | null;
  familyId: string | null;
  isPrivate: boolean;
  customMonthlyFee: string | null;
  privateSchedule: unknown[] | null;
  notes: string | null;
  joinDate: string | null;
  status: 'active' | 'inactive' | 'suspended';
}

export type StudentCreateInput = { id?: string; cardCode?: string; name: string } & Partial<Omit<StudentFields, 'name'>>;

const COLUMN: { [K in keyof StudentFields]: string } = {
  name: 'name',
  phone: 'phone',
  parentName: 'parent_name',
  parentPhone: 'parent_phone',
  groupId: 'group_id',
  discountType: 'discount_type',
  discountValue: 'discount_value',
  discountIsPercent: 'discount_is_percent',
  exemptionReason: 'exemption_reason',
  familyId: 'family_id',
  isPrivate: 'is_private',
  customMonthlyFee: 'custom_monthly_fee',
  privateSchedule: 'private_schedule',
  notes: 'notes',
  joinDate: 'join_date',
  status: 'status',
};

/** Maps defined camel-case fields to a column -> value record (jsonb serialised). */
function toColumns(f: Partial<StudentFields>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [k, col] of Object.entries(COLUMN)) {
    const v = f[k as keyof StudentFields];
    if (v === undefined) continue;
    out[col] = col === 'private_schedule' && v !== null ? JSON.stringify(v) : v;
  }
  return out;
}

@Injectable()
export class StudentsService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    private readonly codes: AccessCodesService,
    private readonly writer: SyncWriter,
    private readonly limits: PlanLimitsService,
    private readonly onboarding: OnboardingService,
  ) {}

  /** Phase 1 REST create: server id and card code, through SyncWriter (tenant seq lock first, R6). */
  async create(tenantId: string, name: string) {
    const { result } = await this.writer.run(tenantId, async (trx) => {
      // Online path: never offline-flagged, over the limit it is a structured 403.
      await this.limits.assertCanCreate(trx, tenantId, 'student').catch((e: unknown) => {
        throw e instanceof PlanLimitError ? e.toHttp() : e;
      });
      const view = await this.createInTrx(trx, tenantId, { name });
      await this.onboarding.studentsChanged(trx, tenantId);
      return view;
    });
    return { id: result.id, name: result.name, cardCode: result.cardCode };
  }

  /**
   * Inserts a student plus both access codes inside the caller's SyncWriter transaction. A taken `cardCode`
   * is replaced by a fresh one (visible in the returned view). Throws CommandRejection on invalid references.
   */
  async createInTrx(trx: Transaction<DB>, tenantId: string, input: StudentCreateInput): Promise<StudentView> {
    const profile = await trx
      .selectFrom('teacher_profiles')
      .select(['timezone', 'exemption_reasons'])
      .where('tenant_id', '=', tenantId)
      .executeTakeFirstOrThrow();
    const { id = newId(), cardCode, ...rest } = input;
    const merged = { discountType: 'none', discountValue: '0', discountIsPercent: true, exemptionReason: null, ...rest };
    this.validate(merged, profile.exemption_reasons);
    if (rest.groupId) await this.requireLiveGroup(trx, tenantId, rest.groupId);

    const cols = toColumns({ ...rest, joinDate: rest.joinDate ?? undefined });
    let inserted: { id: string } | undefined;
    for (let i = 0; i < 6 && !inserted; i++) {
      inserted = await trx
        .insertInto('students')
        .values({
          id,
          tenant_id: tenantId,
          card_code: i === 0 && cardCode ? cardCode : generateCardCode(),
          ...(cols as { name: string }),
          ...(rest.joinDate ? {} : { join_date: sql<string>`(now() at time zone ${profile.timezone})::date` }),
        })
        .onConflict((oc) => oc.columns(['tenant_id', 'card_code']).doNothing())
        .returning('id')
        .executeTakeFirst();
    }
    if (!inserted) throw new Error('could not generate a unique card code');
    await this.codes.createCode(trx, tenantId, id, 'parent');
    await this.codes.createCode(trx, tenantId, id, 'student');
    return (await loadStudentViews(trx, [id]))[0];
  }

  /**
   * Updates the given fields inside the caller's SyncWriter transaction; null when the student does not
   * exist in this tenant, `entity_deleted` when soft-deleted. Unchanged values bump no seq (the feed
   * trigger ignores no-op updates).
   */
  async patch(trx: Transaction<DB>, tenantId: string, id: string, fields: Partial<StudentFields>): Promise<StudentView | null> {
    const cur = await trx
      .selectFrom('students')
      .select(['discount_type', 'discount_value', 'discount_is_percent', 'exemption_reason', 'deleted_at'])
      .where('id', '=', id)
      .where('tenant_id', '=', tenantId)
      .executeTakeFirst();
    if (!cur) return null;
    if (cur.deleted_at) throw new CommandRejection('entity_deleted', 'Student was deleted');
    const profile = await trx
      .selectFrom('teacher_profiles')
      .select('exemption_reasons')
      .where('tenant_id', '=', tenantId)
      .executeTakeFirstOrThrow();
    this.validate(
      {
        discountType: fields.discountType ?? cur.discount_type,
        discountValue: fields.discountValue ?? cur.discount_value,
        discountIsPercent: fields.discountIsPercent ?? cur.discount_is_percent,
        exemptionReason: fields.exemptionReason !== undefined ? fields.exemptionReason : cur.exemption_reason,
      },
      profile.exemption_reasons,
    );
    if (fields.groupId) await this.requireLiveGroup(trx, tenantId, fields.groupId);
    await trx.updateTable('students').set(toColumns(fields)).where('id', '=', id).where('tenant_id', '=', tenantId).execute();
    return (await loadStudentViews(trx, [id]))[0];
  }

  private validate(
    s: { discountType: string; discountValue: string; discountIsPercent: boolean; exemptionReason: string | null },
    reasons: { key: string }[],
  ) {
    if (s.discountIsPercent && Number(s.discountValue) > 100) {
      throw new CommandRejection('validation_failed', 'discountValue must be <= 100 when discountIsPercent');
    }
    if (s.discountType === 'free' && !reasons.some((r) => r.key === s.exemptionReason)) {
      throw new CommandRejection('validation_failed', 'discountType free requires a known exemptionReason');
    }
  }

  private async requireLiveGroup(trx: Transaction<DB>, tenantId: string, groupId: string) {
    const g = await trx.selectFrom('groups').select('status').where('id', '=', groupId).where('tenant_id', '=', tenantId).executeTakeFirst();
    if (!g || g.status === 'deleted') throw new CommandRejection('not_found', 'Group not found');
  }

  list(tenantId: string) {
    return withTenant(this.db, tenantId, (trx) => listStudentViews(trx, tenantId));
  }

  async get(tenantId: string, id: string) {
    const row = await withTenant(this.db, tenantId, async (trx) => (await loadStudentViews(trx, [id]))[0]);
    if (!row || row.deletedAt) throw apiError(404, 'not_found', 'Student not found');
    return row;
  }
}
