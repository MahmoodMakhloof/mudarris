import { Injectable } from '@nestjs/common';
import { Kysely, Transaction } from 'kysely';
import { newId } from '../common/ids';
import type { DB } from '../db/schema';

export const AUDIT_ACTIONS = [
  'auth.signup',
  'auth.login',
  'auth.login_failed',
  'auth.token_reused',
  'auth.password_changed',
  'auth.logout',
  'staff.created',
  'staff.permissions_changed',
  'staff.disabled',
  'staff.enabled',
  'staff.password_reset',
  'access_code.rotated',
  'family_device.redeemed',
  'family_device.revoked',
  // Phase 2a (sync commands)
  'student.deleted',
  // What a student or a group pays: the discount, the exemption, the fee, the price
  'student.terms_changed',
  'group.terms_changed',
  'group.deleted',
  'lesson.deleted',
  'settings.billing_rules_changed',
  'settings.slug_changed',
  'settings.pay_to_changed',
  'settings.media_changed',
  'pending_registration.converted',
  'pending_registration.dismissed',
  'teacher_link.deleted',
  // Phase 2b (money)
  'invoice.generated',
  'invoice.created',
  'invoice.cancelled',
  'invoice.uncancelled',
  'invoice.repriced',
  'invoice.refresh_skipped',
  'invoice.adjusted',
  'invoice.extra_added',
  'invoice.extra_removed',
  'adjustment.proposed',
  'adjustment.confirmed',
  'adjustment.dismissed',
  'payment.recorded',
  'payment.reopened',
  'credit.applied',
  'credit.spent',
  'credit.refunded',
  'money_conflict.raised',
  'money_conflict.resolved',
  'billing_calendar.changed',
  'expense.saved',
  'expense.deleted',
  // Phase 2c (exams)
  'question.created',
  'question.patched',
  'question.deleted',
  'exam.created',
  'exam.patched',
  'exam.questions_set',
  'exam.status_changed',
  'exam.deleted',
  'exam.regraded',
  'exam_result.submitted',
  'exam_result.paper_recorded',
  'exam_result.bonus_set',
  'exam_result.approved',
  'exam_result.grade_changed',
  'exam_result.divergent_submission',
  'essay.graded',
  'exam_lan_secret.rotated',
  // Phase 2d (notifications / password reset)
  'auth.password_reset_requested',
  'auth.password_reset',
  'retention.pruned',
  // The guardian's consent (0043)
  'consent.given',
  'consent.withdrawn',
  // Erasing (0044). A teacher's own rows go with him, so tenant.erased has no tenant; the function writes it itself.
  'student.erased',
  'tenant.erased',
  'account.erasure_requested',
  'account.erasure_withdrawn',
  'account.exported',
  // Phase 6 (billing / admin)
  'billing.subscription_changed',
  'billing.payment_recorded',
  'billing.webhook_rejected',
  'admin.tenant_suspended',
  'admin.tenant_restored',
  'admin.password_link_issued',
  'admin.teacher_contacted',
  'admin.trial_extended',
  'admin.months_granted',
  'admin.referral_resolved',
  'admin.payment_reconciled',
  'admin.payment_recorded',
  // The plans page (tenant null)
  'admin.plan_created',
  'admin.plan_updated',
  'admin.billing_settings_changed',
  // The consent page (tenant null)
  'admin.consent_text_added',
  'admin.consent_switched',
  'admin.contact_changed',
  // Phase 5 (platform admin; tenant null, actorType 'admin')
  'admin.login',
  'admin.login_failed',
  'admin.token_reused',
  'admin.tenant_status_changed',
] as const;
export type AuditAction = (typeof AUDIT_ACTIONS)[number];

export interface AuditEvent {
  tenantId: string | null;
  actorType: 'staff' | 'family' | 'system' | 'admin';
  actorId: string | null;
  action: AuditAction;
  entity: string;
  entityId?: string;
  data?: object;
}

@Injectable()
export class AuditService {
  /** Pass the caller's transaction so the entry commits/rolls back with the change it describes. */
  async record(trx: Transaction<DB> | Kysely<DB>, e: AuditEvent): Promise<void> {
    await this.recordMany(trx, [e]);
  }

  /** Many entries of one change, in one statement. */
  async recordMany(trx: Transaction<DB> | Kysely<DB>, events: AuditEvent[]): Promise<void> {
    if (events.length === 0) return;
    await trx
      .insertInto('audit_log')
      .values(
        events.map((e) => ({
          id: newId(),
          tenant_id: e.tenantId,
          actor_type: e.actorType,
          actor_id: e.actorId,
          action: e.action,
          entity: e.entity,
          entity_id: e.entityId ?? null,
          data: JSON.stringify(e.data ?? {}),
        })),
      )
      .execute();
  }
}
