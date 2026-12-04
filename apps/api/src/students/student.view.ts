import { type Selectable, sql, type Transaction } from 'kysely';
import type { DB, StudentsTable } from '../db/schema';

/** Columns of the student view (`join_date` is read as YYYY-MM-DD text, never a JS Date). */
export const STUDENT_COLUMNS = [
  'id', 'name', 'card_code', 'phone', 'parent_name', 'parent_phone', 'group_id', 'discount_type', 'discount_value',
  'discount_is_percent', 'exemption_reason', 'family_id', 'is_private', 'custom_monthly_fee', 'private_schedule', 'status',
  'notes', 'deleted_at', 'over_limit_at', 'updated_at',
] as const;

const joinDate = sql<string | null>`to_char(join_date, 'YYYY-MM-DD')`.as('join_date');

type Row = Selectable<Pick<StudentsTable, (typeof STUDENT_COLUMNS)[number]>> & { join_date: string | null };

/** The student as REST and the change feed carry it. */
export function studentView(r: Row) {
  return {
    id: r.id,
    name: r.name,
    cardCode: r.card_code,
    phone: r.phone,
    parentName: r.parent_name,
    parentPhone: r.parent_phone,
    groupId: r.group_id,
    discountType: r.discount_type,
    discountValue: r.discount_value,
    discountIsPercent: r.discount_is_percent,
    exemptionReason: r.exemption_reason,
    familyId: r.family_id,
    isPrivate: r.is_private,
    customMonthlyFee: r.custom_monthly_fee,
    privateSchedule: r.private_schedule ?? null,
    status: r.status,
    notes: r.notes,
    joinDate: r.join_date,
    deletedAt: r.deleted_at ? r.deleted_at.toISOString() : null,
    /** Set when the student was created or re-activated past the plan limit (offline-accepted); never cleared. */
    overLimitAt: r.over_limit_at ? r.over_limit_at.toISOString() : null,
    updatedAt: r.updated_at.toISOString(),
  };
}
export type StudentView = ReturnType<typeof studentView>;

/** Loads views by id (includes soft-deleted rows; RLS scopes the tenant). */
export async function loadStudentViews(trx: Transaction<DB>, ids: string[]): Promise<StudentView[]> {
  if (!ids.length) return [];
  const rows = await trx.selectFrom('students').select(STUDENT_COLUMNS).select(joinDate).where('id', 'in', ids).execute();
  return rows.map(studentView);
}

export async function listStudentViews(trx: Transaction<DB>, tenantId: string): Promise<StudentView[]> {
  const rows = await trx
    .selectFrom('students')
    .select(STUDENT_COLUMNS)
    .select(joinDate)
    .where('tenant_id', '=', tenantId)
    .where('deleted_at', 'is', null)
    .orderBy('created_at')
    .orderBy('id')
    .execute();
  return rows.map(studentView);
}
