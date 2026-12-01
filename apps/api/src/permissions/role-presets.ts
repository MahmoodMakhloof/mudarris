import { ALL_PERMISSIONS, Permission as P } from './permission.enum';

export type StaffRole = 'supervisor' | 'cashier' | 'assistant';
export const STAFF_ROLES: readonly StaffRole[] = ['supervisor', 'cashier', 'assistant'];

/**
 * Default permission sets per role (from Badawy's employee form). Owner always has everything.
 * R15: a preset with edit_invoices also has view_payments (reopen / conflict resolution need the
 * payment events and conflicts they act on).
 */
export const ROLE_PRESETS: Record<StaffRole, P[]> = {
  supervisor: [...ALL_PERMISSIONS],
  cashier: [
    P.ViewStudents, P.ViewGroups, P.ViewInvoices, P.ViewPayments, P.EditInvoices, P.CollectPayments,
    P.MarkAttendance, P.ViewAttendance, P.MarkHomework, P.ViewHomework,
  ],
  assistant: [
    P.ViewStudents, P.ViewGroups, P.ViewInvoices, P.ViewPayments, P.EditInvoices, P.ViewExams, P.ViewResults,
    P.MarkAttendance, P.ViewAttendance, P.MarkHomework, P.ViewHomework,
  ],
};
