import { canonicalJson } from '../common/canonical-json';
import type { CommandContext } from '../sync/commands/command.types';
import type { StudentView } from './student.view';

/** What a student pays, apart from his group's price. */
const TERMS = ['discountType', 'discountValue', 'discountIsPercent', 'exemptionReason', 'customMonthlyFee'] as const;

const termsOf = (s: StudentView) => Object.fromEntries(TERMS.map((k) => [k, s[k]]));

/** Whether a command says anything about what the student pays. */
export const touchesTerms = (fields: Partial<Record<(typeof TERMS)[number], unknown>>): boolean => TERMS.some((k) => fields[k] !== undefined);

/**
 * Audits what a student pays when it changed, or when he starts on terms of his own (`before` null): whoever may edit a
 * student may also give him a discount, and the teacher should find it.
 */
export async function auditTerms(ctx: CommandContext, before: StudentView | null, after: StudentView): Promise<void> {
  const now = termsOf(after);
  const was = before && termsOf(before);
  if (was ? canonicalJson(was) === canonicalJson(now) : now.discountType === 'none' && now.customMonthlyFee === null) return;
  await ctx.audit.record(ctx.trx, {
    tenantId: ctx.tenantId,
    actorType: 'staff',
    actorId: ctx.actor.sub,
    action: 'student.terms_changed',
    entity: 'student',
    entityId: after.id,
    data: { before: was, after: now },
  });
}
