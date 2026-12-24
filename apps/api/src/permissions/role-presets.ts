import { ALL_PERMISSIONS, Permission as P } from './permission.enum';

export type StaffRole = 'supervisor' | 'cashier' | 'assistant';
export const STAFF_ROLES: readonly StaffRole[] = ['supervisor', 'cashier', 'assistant'];

/**
 * Default permission sets per role. Owner always has everything, and can tick anything else for one person.
 * - R15: a preset with edit_invoices also has view_payments (reopen / conflict resolution need the payment events and
 *   conflicts they act on).
 * - The assistant only looks at the money: whoever cannot take a payment has no reason to change or undo one. The cashier
 *   puts his own mistakes right, and the teacher sees each undone payment with its two names in the day's drawer.
 * - Both write to the parents: telling them about an absence or a due month is their job.
 */
export const ROLE_PRESETS: Record<StaffRole, P[]> = {
  supervisor: [...ALL_PERMISSIONS],
  cashier: [
    P.ViewStudents, P.ViewGroups, P.ViewInvoices, P.ViewPayments, P.EditInvoices, P.CollectPayments,
    P.MarkAttendance, P.ViewAttendance, P.MarkHomework, P.ViewHomework, P.SendWhatsapp,
  ],
  assistant: [
    P.ViewStudents, P.ViewGroups, P.ViewInvoices, P.ViewPayments, P.ViewExams, P.ViewResults,
    P.MarkAttendance, P.ViewAttendance, P.MarkHomework, P.ViewHomework, P.SendWhatsapp,
  ],
};
